# How Ansible works, and what this module adds

## Introduction

**What Ansible is, and the problem it solves.** A team with a few machines can set each one up by hand. With
dozens, the same steps typed again and again are slow, and no two machines end up quite the same. Ansible is
open-source automation for that problem. You describe the state each machine should be in, such as "this
package is installed" or "this service is running", in a readable YAML file called a **playbook**, and
Ansible makes every machine match it. Its documentation lists the common uses: eliminating repetition,
managing system configuration, deploying software, and rolling updates with zero downtime.

Two design ideas set it apart. It is **agentless**: it reaches each machine over Secure Shell (SSH), "using
SSH with existing OS credentials", OS meaning operating system, so nothing extra is installed there. And it is **idempotent**: "When the
system is in the state your playbook describes, Ansible does not change anything, even if the playbook runs
multiple times" ([Introduction to Ansible](https://docs.ansible.com/ansible/latest/getting_started/introduction.html)).

**Where it came from.** Before Ansible, Michael DeHaan had co-written Func, a tool that
filled the gap between installing machines and configuring them. By his own account Func avoided SSH and had its own daemon infrastructure: a
background program of its own on the machines it managed.

On 23 February 2012 DeHaan made the first commit of Ansible, titled "Genesis". The README he wrote that
day calls it an extra-simple Python interface for doing remote things over SSH, more minimal than Func.

**The name and the company.** The name came from science fiction. Ursula K. Le Guin coined the word "ansible" in her 1966 novel
Rocannon's World, for an imagined system of instant communication across any distance
([Wikipedia, Ansible (software)](https://en.wikipedia.org/wiki/Ansible_(software)), citing Bernardo and
Murphy's critical companion to Le Guin).

The same article, citing the company's own pages, says a company
was founded in 2013 to support and sponsor the project: AnsibleWorks, Inc., later Ansible, Inc., founded
by DeHaan, Timothy Gerla and Saïd Ziouani.

On 16 October 2015 Red Hat announced that it had "signed a
definitive agreement to acquire Ansible, Inc.", and its press release named "Ansible's simple and
agentless approach" as what set it apart from competing tools
([Red Hat press release, 2015](https://www.redhat.com/en/about/press-releases/red-hat-acquire-it-automation-and-devops-leader-ansible)).

**Where it's used today.** Ansible manages far more than Linux servers: its design supports "a large range of
operating systems, cloud platforms, and network devices". The collection index in its documentation lists collections under the names of network vendors such as Cisco, Arista and Juniper
Networks, of the cloud providers Amazon, Microsoft Azure and Google, and of VMware, among many others
([Collection index](https://docs.ansible.com/ansible/latest/collections/index.html)). Red Hat builds a
product on it, Red Hat Ansible Automation Platform, which adds a controller with a web console,
role-based access control and securely stored credentials for teams that run Ansible together
([Red Hat Ansible Automation Platform](https://docs.ansible.com/ansible/latest/reference_appendices/tower.html)).
In this course, the Cybersecurity lab `baseline-scan-remediate` reads an Ansible playbook that OpenSCAP writes
to fix a server's failed hardening rules.

**Where this lesson fits.** This is the first lesson of the module `auto-ansible`, Ansible in depth, which
starts where the Ansible labs of `auto-iac-intro` stopped. It explains the ideas; `ans-reading-precedence`
then covers variable precedence in depth, the series `ans-play-linux-hosts` to `ans-play-network` teaches
each idea hands on, and `ans-troubleshooting` ends the module with tickets. The big picture below sets out the
four questions the module answers.

## Before you start

This module starts where the Ansible labs of `auto-iac-intro` stopped, and doesn't teach them again. They
are the recommended way in, and this lesson's Concepts section gives enough to follow without them:

- `auto-iac-inventory`: an inventory of routers, ad-hoc commands (one module run without a playbook) and facts
  (what Ansible finds out about a host).
- `auto-iac-templates`: `group_vars` and `host_vars`, Jinja2 templates, pushing a configuration to FRRouting (FRR).
- `auto-iac-idempotence`: "ok" against "changed", check mode and diff mode, handlers (tasks that run
  only when another task reports a change), and drift (a device that no longer matches its files).
- `auto-iac-roles`: a role (tasks packaged with their own default values and files), and one file that describes the whole fabric.

Two lessons of this subject help too: `py-reading-data-formats` (YAML and Jinja2, the formats every playbook
is written in) and `gitops-primer` (the repository and review process this module's playbooks live in).
The lesson assumes you can use a Linux shell and know what logging in over Secure Shell (SSH) means.

## The big picture

A team looks after two Linux web servers and two routers. In the `auto-iac` labs one playbook configured
three FRR routers from one controller, and that worked. Then the questions real teams ask arrive. Can the same
tool set up the servers, with their users, packages and services? The modules for the routers come from
somewhere: from where, and which version? The router password must live somewhere: not in the Git
repository, where every clone keeps it forever. And how do you know a playbook works before it runs against
production?

This module answers those four questions, in that order. This lesson explains the ideas; each lab then
teaches them again, hands on, from a controller with Ansible and its collections already installed. Nothing
is downloaded while a lab runs.

```show
title: "Four questions, four labs"
text: "What a team asks once one playbook for three routers works, and where this module answers it."
simplifies: "One line per answer; ans-play-network then takes the same ideas back to FRR and SR Linux."
scene: {type: table}
tables:
  questions:
    columns: [question, answer, lab]
    rows:
      - ["servers too?", "users, packages, a service", ans-play-linux-hosts]
      - ["whose modules, which version?", "collections, FQCNs, pins", ans-play-collections]
      - ["where does the password live?", "Vault, never plain in Git", ans-play-vault]
      - ["does it work before prod?", "lint, check, assert", ans-play-testing]
simulate:
  - caption: "The same tool sets up Linux servers: users, packages from a local repository, a systemd service and its configuration file."
    mark: {questions: {"servers too?": info}}
  - caption: "Modules for routers come in collections. Each is called by its full name and pinned to a version."
    mark: {questions: {"whose modules, which version?": info}}
  - caption: "The router password goes in a Vault-encrypted file: every clone keeps the repository's history forever, so it must never be there in plain text."
    mark: {questions: {"where does the password live?": warn}}
  - caption: "ansible-lint, check mode and assert tasks find mistakes before a playbook reaches production."
    mark: {questions: {"does it work before prod?": ok}}
```

```mermaid
flowchart TD
  P["ans-primer<br/>(this lesson)"] --> V["ans-reading-precedence<br/>where a value comes from"]
  V --> L["ans-play-linux-hosts<br/>users, packages, a service"]
  L --> C["ans-play-collections<br/>FQCNs and versions"]
  C --> S["ans-play-vault<br/>secrets and no_log"]
  S --> T["ans-play-testing<br/>lint, check, assert"]
  T --> N["ans-play-network<br/>FRR and SR Linux"]
  N --> X["ans-troubleshooting<br/>tickets"]
```

## Concepts for this lesson

- **Control node.** Ansible's documentation: "The machine from which you run the Ansible CLI tools". In the
  labs this is the controller.
- **Managed node.** A machine Ansible manages: a server, a router, any computer.
- **Inventory.** The list of managed nodes, sorted into groups, with variables attached to hosts and groups.
- **Playbook, play, task.** A playbook is a YAML file of plays; a play maps a group of hosts to a list of
  tasks; a task is one action, such as "this package is installed".
- **Module.** The code a task runs. The documentation calls modules "the code or binaries that Ansible copies
  to and executes on each managed node (when needed)".
- **Collection.** "A format in which Ansible content is distributed": a named bundle of modules, roles and
  plugins, such as `ansible.posix` or `nokia.srlinux`.
- **Fully Qualified Collection Name (FQCN).** A module's full name, collection first:
  `ansible.builtin.copy` rather than `copy`.
- **Idempotent.** Safe to repeat: the second run of the same task changes nothing, because the module checks
  first and acts only on a difference.
- **Variable precedence.** The fixed order that decides which value wins when a variable is set in more than
  one place.
- **Ansible Vault.** Ansible's encryption for variables and files, so a secret can sit in a repository
  without being readable.
- **Check mode.** A run that reports what would change without changing it: in the documentation's words,
  "just a simulation".

## Push and pull

Picture two ways to keep a chain of shops stocked. In the first, the warehouse sends a van round when it
decides to, and the driver reports back what each shop got. In the second, each shop orders from a catalog
on its own schedule and keeps its own receipts. Neither is wrong; they suit different shops.

Ansible's default is the van: **push**. You run `ansible-playbook` on the control node; it connects out to
each managed node, does the work, and prints each host's result on your screen. Between runs nothing of
Ansible is running on the managed nodes. You see at once what changed and where, but the control node must
be able to reach every machine.

The catalog is **pull**, and Ansible has a tool for it too. `ansible-pull` runs on each managed node, set
"to run via cron"; it pulls the playbooks from a version-control repository, such as a Git repository,
and runs them on that host. The documentation says this "inverts the default push architecture of
ansible into a pull architecture". Each node then needs Ansible installed, a copy of the repository, and a
schedule, and its results stay in that node's logs instead of on your screen.

This module uses push throughout. The labs have no internet connection, and the playbooks live on the
controller, which reaches every managed node over Secure Shell (SSH).

```show
title: The same playbook, pushed and pulled
text: Step through one push run from the controller, then the same work done by ansible-pull on each server.
simplifies: Two servers and one playbook; logins, the cron schedule and Git's own protocol are one arrow each.
stage:
  nodes:
    ctl: {at: [60, 140], icon: "⚙", label: controller}
    web1: {at: [460, 50], kind: server, label: web1}
    web2: {at: [460, 230], kind: server, label: web2}
    repo: {at: [760, 140], icon: "🗄", label: Git repository}
  links: [ctl-web1, ctl-web2, web1-repo, web2-repo]
tables:
  "where the results are":
    columns: [run, who started it, results shown on]
    rows: []
simulate:
  - caption: "Push. You run ansible-playbook on the controller. It opens SSH sessions to web1 and web2 and runs each task on both."
    send: [{from: ctl, to: web1, label: "SSH: run tasks", color: "#1c7ed6"}, {from: ctl, to: web2, label: "SSH: run tasks", color: "#1c7ed6"}]
  - caption: Each server reports, task by task, whether it changed anything. The summary appears on your screen at once.
    send: [{from: web1, to: ctl, label: "changed=1", color: "#2b8a3e"}, {from: web2, to: ctl, label: "ok, changed=0", color: "#2b8a3e"}]
    tables: {"where the results are": {set: [[push, "you, on the controller", "the controller's screen"]]}}
  - caption: "Pull. Now a cron job on web1 starts ansible-pull. It fetches the playbooks from the repository and runs them on web1 itself."
    send: [{from: web1, to: repo, label: "fetch playbooks", color: "#e8590c"}, {from: repo, to: web1, label: "site.yml", color: "#c2255c", at: 0.6}]
    tables: {"where the results are": {set: [["pull on web1", "cron on web1", "web1's own log"]]}}
  - caption: web2's cron job runs at its own time and does the same. The controller isn't involved, and it never had to reach either server.
    send: [{from: web2, to: repo, label: "fetch playbooks", color: "#e8590c"}, {from: repo, to: web2, label: "site.yml", color: "#c2255c", at: 0.6}]
    links: {ctl:web1: down, ctl:web2: down}
    tables: {"where the results are": {set: [["pull on web2", "cron on web2", "web2's own log"]]}}
  - caption: "Same playbook, same end state. Push gave one place to watch and needed a path to every server; pull needed Ansible and a schedule on every server and left the results spread across them."
```

```quiz
question: "A server in a branch office sits behind a firewall that lets no SSH connection in from head office, but it may fetch from the company's Git server. How can Ansible keep it configured?"
choices:
  - text: "Run ansible-pull on the server from cron, so it fetches the playbooks and applies them to itself"
    correct: true
    why: "Pull turns the direction round: the server starts the connection, so nothing has to reach it from outside."
  - text: "Push from the controller as usual; Ansible finds another way in"
    why: "Push needs the control node to connect to the managed node, normally over SSH; a firewall that blocks that blocks the push."
  - text: "It can't: Ansible only pushes"
    why: "Push is the default, but ansible-pull exists exactly for this, as the documentation says it inverts the push architecture."
```

<details class="deeper"><summary>Going deeper: how ansible-pull decides what to run, and when</summary>

Push has one obvious owner of the run: the person at the controller. Pull has none. A cron line on the
node starts it, and nobody is watching. So everything a person would decide in a push run has to be
written down in advance, as options on the `ansible-pull` command. Reading those options is the quickest
way to see what pull really asks of you.

**Which playbook runs.** One repository usually serves many machines, so `ansible-pull` has to pick the
right playbook for the node it is on. Its documentation gives the order: by default it looks for a
playbook named after the host's Fully Qualified Domain Name (FQDN), such as `web1.example.com.yml`, then
one named after the host name alone, "and finally a playbook named local.yml". That gives a simple
pattern: one `local.yml` that every node runs, and a file of its own only for the machine that needs
something different. You can also name the playbook on the command line and skip the search.

**Where it comes from.** These options say which repository, and which version of it:

| Option | What the documentation says | Why you would set it |
|---|---|---|
| `-U <url>` | "URL of the playbook repository" | without it, there is nothing to pull |
| `-C <name>` | "branch/tag/commit to checkout" | pin the node to a reviewed tag instead of whatever is newest |
| `-d <path>` | where on the node the repository is checked out | keep the copy somewhere known, such as a directory only root can write |
| `--full` | "Do a full clone, instead of a shallow one" | by default only recent history is fetched; this fetches all of it |
| `--clean` | "modified files in the working repository will be discarded" | someone edited the local copy by hand; throw those edits away |

`-C` is the one that ties pull to the review process of `gitops-primer`. A node that follows the `main`
branch runs every change the moment it merges. A node pinned to a tag runs only what someone chose to
release, and moving the tag is the release.

**When it runs.** Two options change the timing of a run:

- `-o`, `--only-if-changed`: "only run the playbook if the repository has been updated". Most cron runs
  find nothing new, so this saves the work. It has a cost worth seeing clearly: if someone changes the
  node by hand, the playbook doesn't run again until the repository changes, so the hand edit stays.
  Without `-o`, each run puts the node back to the state the playbook describes.
- `-s <n>`, `--sleep`: sleep for a random interval between 0 and `n` seconds before starting. A thousand
  nodes with the same cron line would otherwise all fetch from the Git server in the same second; a
  random delay spreads them out.

**Why pull scales, and what it costs.** The documentation says the pull design "has near-limitless
scaling potential". The reason is in the picture above: in pull, the controller does no work per host,
because there is no controller in the run. Each node does its own work. The cost is everything push gave
for free. Each node needs Ansible installed, a way to read the repository, and a schedule. And the
results are spread over each node's own log, so you need some other way to learn that web37's run has
been failing since Tuesday.

This module uses push, as the main text says, for exactly these reasons: one controller already reaches
every node, and you want to see each result as it happens.

</details>

## Agentless: what runs where when a task runs

Ansible is called **agentless**: there is no Ansible program to install and keep running on each machine. Its
documentation lists the benefit as "low maintenance overhead by avoiding the installation of additional
software", and says it uses "SSH with existing OS credentials", OS meaning operating system. A Linux managed
node needs only what most already have: a user account that can log in over SSH to a shell, and Python,
because Ansible "requires Python to run Ansible-generated Python code" there.

Being agentless was the first decision Ansible made, and its author, Michael DeHaan, wrote it down on day one. The
principles in his first README start: dead simple setup; **no server or client daemons, uses existing SSHd**
(the SSH server already on the machine); no additional software required on client boxes. Modules were to be
copied to the target, run there, and gone, using no resources afterwards. The Introduction tells where
the project and its name came from.

That is the design this Part describes. Ansible on the managed node today still means an SSH login and
Python, and nothing left running when the task is done.

```show
title: Ansible's first README, 23 February 2012
text: "The principles DeHaan listed on the day of the first commit (Ansible README at commit 288ce6b, 23 February 2012), next to the tool he had co-written before."
simplifies: "Four of the README's eleven principles; SSH keys, parallel runs and the API are left out. One control machine and two managed machines stand for any number."
stage:
  nodes:
    ctl: {at: [40, 130], kind: host, label: control machine}
    m1: {at: [420, 40], kind: server, label: managed machine}
    m2: {at: [420, 220], kind: server, label: managed machine}
  links:
    - ctl-m1
    - ctl-m2
tables:
  "on each managed machine":
    columns: [question, answer]
    rows: []
simulate:
  - caption: "Before: Func, which DeHaan co-wrote, avoided SSH and ran its own daemon infrastructure on the machines it managed (Ansible README, 2012)."
    ports: {m1:ctl: {text: Func daemon, tone: warn}, m2:ctl: {text: Func daemon, tone: warn}}
    tables: {"on each managed machine": {set: [[Func, its own daemons]]}}
  - caption: "Ansible's README, day one, 23 February 2012: no server or client daemons. It logs in through the SSH server already there."
    send:
      - {from: ctl, to: m1, label: SSH login}
      - {from: ctl, to: m2, label: SSH login}
    ports: {m1:ctl: {text: existing SSHd, tone: ok}, m2:ctl: {text: existing SSHd, tone: ok}}
    tables: {"on each managed machine": {set: [[daemons, "none: existing SSHd"]]}}
  - caption: "No additional software required on client boxes, so there is nothing to install before the first run."
    tables: {"on each managed machine": {set: [[software to install, none]]}}
  - caption: "Modules are transferred to the target and run there; they do not stay active or use resources. That is still how a task runs, as the next card shows."
    send:
      - {from: ctl, to: m1, label: module}
      - {from: m1, to: ctl, label: result, at: 0.8}
    ports: {m1:ctl: {text: "ran, then gone", tone: ok}}
    tables: {"on each managed machine": {set: [[modules, "copied, run, gone"]]}}
```

Leaning on the SSH already there means a playbook opens many SSH sessions, so how Ansible speaks SSH
matters. OpenSSH can keep a connection open for reuse, with its ControlPersist option. The alternative is
Paramiko, an SSH library written in Python. Ansible's frequently asked questions compare them so:
"Paramiko is great for starting out, but the OpenSSH type offers many advanced options."

Here is what happens when the task "the `nginx` package is installed" runs against a Linux server:

1. The control node renders the task's arguments for that host from its variables.
2. It connects to the server over SSH and copies the module's code across.
3. The server's Python runs the module. The module looks first (is the package installed?) and acts only if
   the answer is no. That check is what makes the task idempotent.
4. The module reports back whether it changed anything, and the control node prints `ok` or `changed`.

The playbook runs this way task by task: "after a task has executed on all target machines, Ansible moves to
the next task". So all servers finish task 1 before any starts task 2.

<details class="deeper"><summary>Going deeper: what lands on the server during one task</summary>

Step 2 above says the controller "copies the module's code across". That is true, and the real step is
a little cleverer. Knowing it explains what you see with `-vvv`, and one setting that can make a run
much faster.

A module is rarely one file. It imports helper code from Ansible's `module_utils`, shared Python that many
modules use, for example to parse arguments or to run a command. The managed node has none of that
installed, which is the whole point of agentless. So the controller packs it up. Ansible's developer guide
calls the packing the **AnsiballZ framework**, and describes it so:

1. The controller builds a zip file that holds the module file and the files in `ansible/module_utils`
   that the module imports.
2. The zip file is Base64-encoded, turning it into plain text, and "wrapped in a small Python script
   which decodes the Base64 encoding".
3. That one script is what goes to the managed node. There, the wrapper places the zip file into a
   temporary directory and extracts the module script into the same directory.
4. The managed node's Python runs the module. At the end the module "formats the data that it wants to
   return as a JavaScript Object Notation (JSON) string and prints the string to its stdout", its
   standard output.
5. Back on the controller, an **action plugin** "receives the JSON string, parses it into a Python
   dictionary", and hands it on. It also cleans up the temporary files afterwards.

Action plugins, the guide says, "always execute on the control node". The one in step 5, which the guide
calls the *normal* action plugin, is the controller's half of an ordinary task: so even a task that runs
on the server has part of its work done on the controller.

`ans-play-linux-hosts` shows these steps in a real run. With `-vvv`, the `ping` module's output includes
the SSH login, the search for the server's Python, a `PUT` of a file named `AnsiballZ_ping.py`, and the
`rm -f -r` that removes it at the end. The search for Python is the setting `INTERPRETER_PYTHON`, whose
default is `auto`: Ansible discovers the interpreter on each target instead of assuming a path.

**Keeping the files, for debugging.** The setting `DEFAULT_KEEP_REMOTE_FILES`, default `False`,
"enables/disables the cleaning up of the temporary files Ansible used to execute the tasks on the remote".
Switched on, the AnsiballZ file stays in the temporary directory after the task, so you can read exactly
what ran. It is a debugging aid, not something to leave on.

**Pipelining: no file at all.** Copying a file, running it and deleting it are separate operations over
the SSH connection, repeated for every task on every host. The setting `ANSIBLE_PIPELINING` skips the
file. The developer guide says Ansible can then run the module "by piping it into the remote interpreter's
stdin", its standard input, which "only works with modules written in Python". The configuration reference
says pipelining "reduces the number of network operations required" and "can result in a very
significant performance improvement when enabled".

So why is it off by default? Because of `sudo`. The same reference says it "conflicts with privilege
escalation (become)": with `sudo` you must first disable `requiretty` in `/etc/sudoers` on every managed
host, "which is why it is disabled by default". And it is switched off again if
`DEFAULT_KEEP_REMOTE_FILES` is on, because there is no file to keep. The two settings are a trade: a
faster run, or a file you can inspect.

**Where the default SSH connection came from.** Release 1.2.1 of 4 July 2013 made the default connection "smart": it checks
whether the system's OpenSSH supports ControlPersist, OpenSSH's option for keeping a connection open for
reuse, and uses OpenSSH if so, with Paramiko as the fallback
([Ansible 1.x changelog](https://github.com/ansible/ansible/blob/stable-1.9/CHANGELOG.md)).

</details>

<details class="deeper"><summary>Going deeper: forks, strategies and rolling changes</summary>

"All servers finish task 1 before any starts task 2" sounds as if Ansible works on every host at once. It
doesn't quite. Three ideas decide how many hosts are worked on at a time, and in what order.

**Forks: how many at once.** Ansible's strategy documentation describes the default run so: "Ansible
runs each task on all hosts affected by a play before starting the next task on any host, using 5
forks." A fork is one worker process on the controller, and the setting `DEFAULT_FORKS` is the "maximum
number of forks Ansible will use to execute tasks on target hosts", default `5`. With two servers, as in
`ans-play-linux-hosts`, both are handled at once. With fifty, task 1 runs on five hosts at a time until all
fifty are done, and only then does task 2 start. Raising forks makes big runs faster, at the price of more
load on the controller.

**Strategy: who waits for whom.** The default strategy is called `linear` (setting `DEFAULT_STRATEGY`,
default `linear`): every host waits at the end of each task for the slowest one. The `free` strategy
"allows each host to run until the end of the play as fast as it can". A fast host doesn't wait for a slow
one. The output is then harder to read, because hosts report different tasks at the same moment.

**serial: a rolling change.** The most important of the three for production is the play keyword
`serial`. With `serial: 3`, the documentation says, "Ansible would execute the play completely (both
tasks) on 3 of the hosts before moving on to the next 3 hosts". It can also be a percentage of the play's
hosts, or a list of batch sizes: with `serial: [1, 5]`, "the first batch would contain a single host, the
next would contain 5 hosts".

Why would you want this? Picture a play that changes the configuration of ten web servers behind a load
balancer. Without `serial`, a bad change reaches all ten in the same task, and the site is down. With
`serial: [1, 5]`, the first batch is one server. If the change breaks it, the play can stop there, with
nine servers still serving.

That "can stop there" needs one more keyword, because by default a failure doesn't stop the play. The
error-handling guide says a host that fails a task stops running tasks, and the play continues on the
other hosts. Two keywords change that:

- `max_fail_percentage` aborts the rest of the play when too many hosts in a batch fail. The
  documentation's example: "if more than 3 of the 10 servers in the first (or any) batch of servers
  failed, the rest of the play would be aborted". The percentage must be *exceeded*, not just reached.
- `any_errors_fatal: true` is the strictest: "Ansible finishes the fatal task on all hosts in the current
  batch and then stops executing the play on all hosts."

A host that can't be reached at all is different again: Ansible marks it `UNREACHABLE` and removes it
from the active hosts for the run.

**Smaller tools.** Three more keywords come up in the same situations. `throttle` "limits the number of
workers for a particular task", for a task that must not run on many hosts at once, such as one that
calls a fragile API. `run_once: true` runs a task "only on the first host in your batch of hosts", for
example to send one notification. And `order` sets the order hosts are taken in: `inventory` (the
default), `reverse_inventory`, `sorted`, `reverse_sorted` or `shuffle`.

The assert tasks of `ans-play-testing` belong with `serial`. An assert after the change makes the first
batch fail when the change is bad, and the failure settings make that failure stop the rest.

</details>

```quiz
question: "A play with serial: [1, 5] and max_fail_percentage: 0 changes ten web servers. The change breaks the first server, and its assert task fails. What happens to the other nine?"
choices:
  - text: "Nothing: the first batch was one host, its failure exceeded 0%, and the rest of the play is aborted"
    correct: true
    why: "serial makes the first batch a single host, and max_fail_percentage stops the play when a batch's failures exceed the limit, so the bad change never reaches the other nine."
  - text: "They get the change anyway, in batches of five, because a failure only stops the failed host"
    why: "That is the default without max_fail_percentage or any_errors_fatal. Here the limit is 0%, and one failure in a batch of one exceeds it."
  - text: "All ten get the change at once, because serial only applies to the first task"
    why: "serial runs the whole play on one batch before the next batch starts; it isn't per task."
```

Routers are different. The documentation says it plainly: "Because the majority of network devices can not
run Python," and therefore "the Ansible network modules are executed on the Ansible control node". The module
runs on the controller and talks to the device through a **connection plugin**:

| Connection | Speaks | Used in this module for |
|---|---|---|
| `ansible.builtin.ssh` (the default) | SSH, then runs Python on the target | the Linux servers |
| `ansible.netcommon.network_cli` | the device's Command-Line Interface (CLI) over SSH | FRR, through the `frr.frr` collection |
| `ansible.netcommon.httpapi` | an Application Programming Interface (API) over the Hypertext Transfer Protocol (HTTP) or HTTP Secure (HTTPS) | SR Linux, through `nokia.srlinux` and its JSON Remote Procedure Call (JSON-RPC) interface |
| `ansible.netcommon.netconf` | Extensible Markup Language (XML) over SSH: the Network Configuration Protocol (NETCONF) | not used here; `py-net-netconf` teaches NETCONF |

The `auto-iac` labs used the first row for routers too. Their FRR image is Alpine Linux with Python 3, so the
ordinary SSH connection and modules worked, as `auto-iac-inventory` explains. A commercial router usually has
no Python, which is why vendor collections exist; `ans-play-network` uses them on this lab's FRR and SR Linux
nodes and compares them with `auto-iac`'s template push.

<details class="deeper"><summary>Going deeper: persistent connections, and where a network task keeps its state</summary>

A Linux task opens an SSH session, copies a file, runs it and is done. Talking to a router's CLI is
slower to start: log in, wait for the prompt, perhaps enter a privileged mode, and only then send the
command. Doing that again for every task would spend much of the run logging in. So the network
connection plugins (`network_cli`, `httpapi`, `netconf`) are **persistent**: the connection is opened
once and reused by the following tasks for that device.

Ansible's network documentation puts the benefit plainly: "With persistent connections, you can define
the hosts and credentials only once, rather than in every task." You also set the `network_os` variable
(in the inventory, `ansible_network_os`), so Ansible knows which platform's plugins to use. The older way,
`ansible_connection: local`, "has been deprecated" in favor of these persistent types.

**Where the connection lives.** The network troubleshooting guide describes a background process,
`ansible-connection`, that holds the session to the device; failures there are what produce the error
"unable to open shell". It keeps a socket file on the control node, under `~/.ansible/pc`. Two timeouts
decide its life, both 30 seconds by default:

| Setting | What it controls (configuration reference) |
|---|---|
| `PERSISTENT_CONNECT_TIMEOUT`, default 30 | "how long the persistent connection will remain idle before it is destroyed" |
| `PERSISTENT_COMMAND_TIMEOUT`, default 30 | "the amount of time to wait for a response from a remote device before timing out" |

The second one bites in practice. A command that the device takes longer than 30 seconds to answer fails with a log line like "command timeout triggered, timeout value is 30
secs". The guide's fix is to raise it: globally with `ANSIBLE_PERSISTENT_COMMAND_TIMEOUT` or
`command_timeout` in `ansible.cfg`, or for one task with the variable `ansible_command_timeout`.

**Privileged mode.** Many network devices have a privileged mode for configuration changes. The
documentation calls it "the `enable` mode (the equivalent of `sudo` in \*nix administration)". In a play
it is `become: true` with `become_method: enable`, and it works only with `network_cli` or `httpapi`.

**What stays on the controller.** Because the module runs on the controller, so do its side effects.
"Network modules write backup files on the control node", usually in a `backup` directory under the
playbook's root, and they "do not update configuration files on the managed nodes". A configuration
backup taken by a network module is therefore on the controller's disk, which is one more reason the
quiz below has the answer it has.

**Seeing what was sent.** Logging is off by default, because "logging is very verbose". Setting
`ANSIBLE_LOG_PATH` (or `log_path`) turns it on, and the device conversation is written there. The guide
warns that those messages can include passwords in plain text, so a debug log of a network run must be
treated like the vault password itself, and deleted when the problem is found.

</details>

```show
title: One task on a Linux server, one on SR Linux
text: Watch where the module's code runs in each case.
simplifies: One task per host; the SSH login, the module's temporary files and SR Linux's login are one arrow each.
stage:
  nodes:
    ctl: {at: [80, 140], icon: "⚙", label: controller}
    web1: {at: [480, 40], kind: server, label: "web1 (Linux)"}
    srl1: {at: [480, 240], kind: router, label: "srl1 (SR Linux)"}
  links: [ctl-web1, ctl-srl1]
tables:
  "where the module ran":
    columns: [host, module ran on, result]
    rows: []
simulate:
  - caption: "Task on web1: the package should be installed. The controller copies the module's Python code to web1 over SSH."
    send: [{from: ctl, to: web1, label: "SSH: module code", color: "#1c7ed6"}]
  - caption: web1's own Python runs the module. It finds the package missing, installs it, and reports changed.
    ports: {web1:ctl: {text: python3 runs it, tone: info}}
    send: [{from: web1, to: ctl, label: "changed", color: "#2b8a3e"}]
    tables: {"where the module ran": {set: [[web1, web1, changed]]}}
  - caption: "Task on srl1: an interface description should be set. SR Linux isn't asked to run Python. The module runs on the controller."
    ports: {web1:ctl: null, ctl:srl1: {text: module runs here, tone: info}}
  - caption: The module, using the httpapi connection, sends a JSON-RPC request with the wanted configuration and reads the reply.
    send: [{from: ctl, to: srl1, label: "JSON-RPC request", color: "#e8590c"}, {from: srl1, to: ctl, label: "reply", color: "#c2255c", at: 0.6}]
    tables: {"where the module ran": {set: [[srl1, "the controller", "changed or ok"]]}}
  - caption: "Both tasks reached their state. On the Linux server the module ran on the server; for the router it ran on the controller and spoke the router's own API."
    ports: {ctl:srl1: null}
```

```quiz
question: "A playbook configures a router that has no Python, using the network_cli connection. The controller's disk fills up and the play fails. Which machine ran out of space for the module's work?"
choices:
  - text: "The controller: network modules run on the control node and only send CLI commands to the router"
    correct: true
    why: "With network_cli the module runs on the controller and talks to the device over SSH; the router just receives commands."
  - text: "The router, because modules are always copied to the managed node"
    why: "That is true for Linux managed nodes with Python, not for network modules, which the documentation says run on the control node."
  - text: "Neither: modules run in memory only"
    why: "Where the module runs matters: on the managed node for the default SSH connection, on the controller for network connections."
```

## Modules, collections and fully qualified names

Ansible comes in two sizes. **ansible-core** is "a minimalist language and runtime package containing a set
of built-in modules and plugins". The package called **ansible** is "a much larger 'batteries included'
package, which adds a community-curated selection of Ansible Collections". The `auto-iac` labs used only
ansible-core's built-in modules. This module's controller has ansible-core plus a fixed set of collections,
installed when the image was built from files checked by their hash.

A **collection** has a two-part name, `namespace.collection`: `ansible.posix` (Portable Operating System
Interface tools such as `sysctl`), `community.general`, `nokia.srlinux`. Its modules then have three-part
names, the **FQCN**: `ansible.posix.sysctl`, `nokia.srlinux.config`. ansible-core's own modules live in the
collection `ansible.builtin`, so `copy` is `ansible.builtin.copy`.

Why write the long name? A short name such as `config` could exist in several collections. Ansible's
`collections:` keyword "merely creates an ordered 'search path'" for short names, and it has two traps: roles
"do not inherit the collections set by the playbook", and filters, lookups and tests need their FQCN anyway.
The documentation's advice is direct: "we recommend you always use FQCN". ansible-lint's `fqcn` rule enforces
it, because "declaring an FQCN ensures that an action uses code from the correct namespace".

**Why collections exist at all.** The porting guide for Ansible 2.10 says that "in Ansible 2.10, many
plugins and modules have migrated to Collections on Ansible Galaxy", and that "since 2.10, Ansible consists of two parts": the engine and a set of collections
([Ansible 2.10 porting guide](https://docs.ansible.com/ansible/latest/porting_guides/porting_guide_2.10.html)).

The guide doesn't give the reason, but the release announcement for ansible-base 2.10 does: the split
"to decouple Ansible engine releases from Ansible content releases", so that "the collections can be released
on independent timelines" ([Ansible forum, 13 August 2020](https://forum.ansible.com/t/new-release-ansible-base-2-10-0/33609)).
The docs' glossary gives the benefit: collections release independently "so features can be available
sooner to users" ([Ansible glossary](https://docs.ansible.com/ansible/latest/reference_appendices/glossary.html)).

The result, for a team, is that each collection carries its own version number, apart from ansible-core's,
so every project now has versions to choose and record: the subject of the next paragraphs.

**Versions.** Every collection has a version that "must be compatible with semantic versioning": three
numbers, major.minor.patch, where a new major number may break what worked before. A collection lists the
other collections it depends on, with version ranges, and `ansible-galaxy collection install` accepts a range
too (`>=`, `<`, `==`), installing "the most recent version that meets the range". It can install from a file
as well as from Ansible Galaxy, the public hub: that is how the image got its collections without a lab ever
reaching the internet.

Semantic versioning is a published specification. It was written against what it calls "dependency hell", where
version numbers locked too tightly, or accepted too loosely, keep a project from upgrading safely.

Its fix is to give each of the three numbers a meaning: the major number changes "when you make incompatible API changes", the minor number when
you add backward-compatible functionality, the patch number for backward-compatible bug fixes
([Semantic Versioning 2.0.0](https://semver.org/)). A version range such as "at least 2.0, below 3.0"
only works because of that promise.

Where does Ansible find them? It searches the directories in `collections_path`, by default
`~/.ansible/collections` and then `/usr/share/ansible/collections`, and also Python's own package
directories. So one collection can be installed twice, at two versions, in two places.
`ansible-galaxy collection list` shows every collection it finds, with the path and version of each, and the
documentation's own example lists one collection twice. When a module behaves differently from its
documentation, that list is the first thing to read; `ans-play-collections` teaches it.

```show
title: Two copies of one collection
text: "A controller's image has the team's collection lab.ops at the version the team pinned. Then someone installs it again, without the project's settings."
simplifies: "lab.ops from ans-play-collections stands in for any collection; for this run its 1.1.0 was put in the system directory, as an image would. The install's progress lines are left out."
scene: {type: terminal, host: "root@ctl: /root", prompt: "#", from: "throwaway in ans-play-collections, ansible-core 2.19.11 (Dec 21)"}
simulate:
  - caption: "Outside a project with its own ansible.cfg, Ansible searches two directories: the home directory's first, then the system's."
    run:
      cmd: ansible-config dump | grep ^COLLECTIONS_PATHS
      out: "COLLECTIONS_PATHS(default) = ['/root/.ansible/collections', '/usr/share/ansible/collections']"
      hl: {"/root/.ansible/collections": info, "/usr/share/ansible/collections": info}
  - caption: "The image put lab.ops in the system directory, at the version the team pinned and tested. The list shows one copy."
    run:
      cmd: ansible-galaxy collection list lab.ops
      out: |
        # /usr/share/ansible/collections/ansible_collections
        Collection Version
        ---------- -------
        lab.ops    1.1.0
      hl: {"1.1.0": ok}
  - caption: "A user installs an older release file without saying where. It lands in the first directory of the search path, the home directory."
    run:
      cmd: ansible-galaxy collection install /srv/collections/lab-ops-1.0.0.tar.gz --offline
      out: |
        Installing 'lab.ops:1.0.0' to '/root/.ansible/collections/ansible_collections/lab/ops'
        lab.ops:1.0.0 was installed successfully
      hl: {"/root/.ansible/collections": warn}
  - caption: "The list now shows two copies, each with its path and version. A run by that user finds the home directory's 1.0.0 first: the copy the team never tested. Pinning the version in a requirements file, and installing only from it, keeps every controller on one copy."
    run:
      cmd: ansible-galaxy collection list lab.ops
      out: |
        # /root/.ansible/collections/ansible_collections
        Collection Version
        ---------- -------
        lab.ops    1.0.0

        # /usr/share/ansible/collections/ansible_collections
        Collection Version
        ---------- -------
        lab.ops    1.1.0
      hl: {"lab.ops    1.0.0": warn, "lab.ops    1.1.0": ok}
```
```quiz
question: "A play sets collections: [ansible.posix] and calls sysctl by its short name; it works. The same short name inside a role the play uses fails to resolve. Why?"
choices:
  - text: "Roles don't inherit the play's collections search path; ansible.posix.sysctl works in both places"
    correct: true
    why: "The collections keyword is only a search path for that play, and the documentation says roles don't inherit it. The FQCN needs no search."
  - text: "The role needs its own copy of the ansible.posix collection installed"
    why: "One installed copy serves every play and role; the problem is how the short name is looked up, not what is installed."
  - text: "Short names never work for modules from collections"
    why: "They work through the collections keyword in the play itself; it's the role that doesn't see that keyword."
```

<details class="deeper"><summary>Going deeper: two version numbers, and ansible.builtin against ansible.legacy</summary>

"Which version of Ansible?" has two answers, and mixing them up causes real confusion in bug reports and
in requirement files.

**ansible-core and the ansible package.** The two sizes from the main text have their own version
numbers. ansible-core has numbers like 2.19 (the labs' controller has ansible-core 2.19.11). The
`ansible` package has numbers like 12, and each major version of it is built on one ansible-core
version. Ansible's release and maintenance page lists them:

| `ansible` package | built on ansible-core |
|---|---|
| 11.x | 2.18 |
| 12.x | 2.19 |
| 13.x | 2.20 |

The two move at different speeds. "Approximately every 6 months, in May and November ansible-core
releases a new *Major* release", the page says; for ansible-core a major release is a change of the
second number, 2.18 to 2.19. The `ansible` package "follows semantic versioning rules", and its major
releases "can contain breaking changes in the modules and other plugins" of the collections it includes,
and in core features.

So "we run Ansible 12" tells a colleague which ansible-core they have, and which set of community
collections came with it. "We run ansible-core 2.19 with these pinned collections", which is what this
module's controller has, says more, because every collection's version is chosen, not inherited from the
bundle. It is the same idea as the rest of this Part: write down exactly what runs.

**ansible.builtin and ansible.legacy.** The lint output later in this lesson says: "Use
`ansible.builtin.shell` or `ansible.legacy.shell` instead." Both are full names for a module that ships
with ansible-core, so why two?

They differ in one thing: whether a local file can replace the module. ansible-lint's `fqcn` rule page
explains the choice. "In most cases you should declare the `ansible.builtin` collection for internal
Ansible actions." But "you should declare the `ansible.legacy` collection if you use local overrides
with actions". A **local override** is your own module or action of the same short name, which Ansible may find before
the built-in one. `ansible.builtin.shell` always means
the module shipped with ansible-core. `ansible.legacy.shell` means "the local override if there is one,
otherwise the built-in".

That is the reason `ansible.builtin` is the safe default: the name says exactly which code runs, which
is the whole point of a full name. `ansible.legacy` exists for content that really does depend on an
override, and it is a flag to a reviewer that it does.

The `fqcn` rule has several parts, each with its own id, which you see in its output:
`fqcn[action-core]` "checks for FQCNs from the `ansible.legacy` or `ansible.builtin` collection",
`fqcn[action]` the same for other collections' modules, and `fqcn[keyword]` asks you to "avoid
`collections` keyword by using FQCN for all plugins, modules, roles and playbooks", the search-path
trap from the main text.

**Why modules moved into collections.** Jeff Geerling's notes from the AnsibleFest Atlanta 2019 contributor summit add the background to the move of modules into collections: the backlog
of issues and pull requests "has been growing at an increasing rate over time", and the move starts with
modules and plug-ins "because major Ansible contribution and support issues currently revolve around them"
([Geerling, 2019](https://www.jeffgeerling.com/blog/2019/notes-ansiblefest-atlanta-2019-ansible-contributor-summit/)).

**Semantic versioning.** The specification "was originally authored by Tom Preston-Werner", a cofounder of
GitHub ([Semantic Versioning 2.0.0](https://semver.org/)).

</details>

<details class="deeper"><summary>Going deeper: requirements files, and checking what is installed</summary>

The show card above ends with advice: pin the version in a requirements file, and install only from it.
Here is what that file holds, and what Ansible can check about a collection once it is installed.

**The requirements file.** Ansible's installation guide: "You can set up a `requirements.yml` file to
install multiple collections in one command." Each entry can carry:

| Key | What it says |
|---|---|
| `name` | the collection, such as `ansible.posix`, or a path or URL, depending on `type` |
| `version` | a version or a range, such as `"2.2.2"` (the lab pins `ansible.posix` so) or `>=1.0.0,<2.0.0`; with no version, the default `*` means "the most recent version" |
| `source` | which Galaxy server to fetch it from |
| `type` | where it comes from: `galaxy`, `file`, `git`, `url`, `dir` or `subdirs` |
| `signatures` | extra signatures to check it against |

`ansible-galaxy collection install -r requirements.yml` installs what the file lists.
`ansible-galaxy install -r requirements.yml` installs roles and collections from the same file. In
`ans-play-collections` Task 1 you write this file for the six collections the series uses, pinned to the
versions the controller has, and install from it with `--offline`, so it uses only what is already there.

A range in `version` is a trade. `>=1.0.0,<2.0.0` accepts bug fixes and new features but no new major
version, which is where semantic versioning puts breaking changes. An exact `==` accepts nothing new at
all. Teams that need every controller to behave the same pin exactly, and change the pin in a reviewed
commit.

**One version per place.** The guide says "You can only have one version of a collection installed at a
time". On disk this is literal: a collection lives in one folder,
`ansible_collections/<namespace>/<name>`, under a collections directory, as the install line in the show
card shows (`…/ansible_collections/lab/ops`). The two copies in the show card could only exist because they were in two *different*
directories of the search path.

**Signatures.** A collection on a Galaxy server can be signed. Installing with `--keyring` and a file of
trusted public keys makes `ansible-galaxy` check the signatures, and if verification fails, "the
collection will not be installed". This answers a different question from the version pin. The pin says
*which* release; the signature says the release really came from whoever signed it.

**Verify: has anyone changed it since?** `ansible-galaxy collection verify` checks that "the content of
the installed collection matches the content of the collection on the server", by comparing checksums. If
someone has edited a module inside an installed collection, "the altered files are listed under the
collection name"; when everything matches, it prints nothing. Two limits from the same page: it needs to
reach the server it compares with (with `--offline` it can only use signature data it saved earlier), and
it doesn't check a collection's dependencies for you.

The labs' controller never reaches a Galaxy server, so `verify` doesn't run there. The image does the
equivalent work earlier: its collections were installed from files checked by their hash when the image
was built, as the main text says. Same idea, done once at build time.

</details>

## Where a variable's value comes from

A variable can be set in the inventory, in `group_vars` and `host_vars` files, in a role, in the play, by a
task, or on the command line. Before a play runs, Ansible "merges and flattens variables to the specific
host": each host ends up with one value per name. When two places set the same name, the precedence order
decides. The documentation lists 22 levels; these are the ones this module meets, lowest first:

| Level (1 is lowest) | Where it is set | Example |
|---|---|---|
| 1 | `-u` and other command-line options (not variables) | `ansible-playbook -u admin` |
| 2 | role defaults (`roles/x/defaults/main.yml`) | the role's default port |
| 4–7 | `group_vars/all`, then a group's own `group_vars` | the servers' time zone |
| 9–10 | `host_vars/<host>` | web2's own port |
| 12 | play `vars:` | a value written in the play |
| 15 | role vars (`roles/x/vars/main.yml`) | a value the role fixes |
| 19 | registered results and `set_fact` | a value a task worked out |
| 22 | extra vars (`-e`), which "always win" | `-e web_port=8081` |

Two consequences surprise people. A host's own `host_vars` beats its group's, and a child group beats its
parent, so the more specific place wins. And the `-u admin` you typed loses to an `ansible_user` written in
the inventory, because command-line options are below every variable. `ans-reading-precedence` goes through
the order in depth, with the ways to see which value a host really got, and the troubleshooting lab relies
on it.

```show
title: "One name, set three times, on web2"
text: "web_port is set by a role default, by the webservers group, and by web2's own file. Then someone types -e."
simplifies: "Three of the runs from ans-reading-precedence's project; only the debug task's output is shown."
scene: {type: terminal, host: "root@ctl: /tmp/prec", prompt: "#", from: "throwaway web1/web2 project on the ans-play ctl, ansible-core 2.19.11 (Dec 21)"}
simulate:
  - caption: "Role default 80, group_vars/webservers 8080, host_vars/web2 8081: the most specific place, web2's own file, wins."
    run:
      cmd: ansible-playbook -i inventory.yml site.yml
      out: |
        ok: [web2] => {
            "web_port": 8081
        }
      hl: {'"web_port": 8081': ok}
  - caption: "Extra vars on the command line are the top level: they win over every file."
    run:
      cmd: ansible-playbook -i inventory.yml site.yml -e web_port=9000
      out: |
        ok: [web2] => {
            "web_port": "9000"
        }
      hl: {'"web_port": "9000"': ok}
  - caption: "Nothing warned about the three lower values: precedence picks one in silence. ans-reading-precedence shows how to find which sheet a value came from."
    run:
      hl: {'"web_port": "9000"': info}
```

```quiz
question: "The inventory sets ansible_user: ops for r1. You run ansible-playbook -u admin site.yml. Which user does Ansible log in to r1 as?"
choices:
  - text: "ops: -u is a command-line option, the lowest level, and loses to any variable such as ansible_user in the inventory"
    correct: true
    why: "Command-line options such as -u sit at level 1, below every variable. Only extra vars (-e ansible_user=admin) would beat the inventory."
  - text: "admin, because what you type on the command line always wins"
    why: "That is true of extra vars given with -e, the top level. -u is an option, not a variable, and it is at the bottom."
  - text: "Neither: Ansible stops with an error because the user is set twice"
    why: "Precedence picks one value in silence; setting a name in two places is normal and never an error."
```

## Secrets: Ansible Vault and no_log

The playbooks live in Git, and `gitops-primer` explains why that is a problem for secrets: everyone who clones
the repository gets every version of every file, forever. A router password in plain text in `group_vars` is
leaked the moment it is pushed.

**Ansible Vault** "encrypts variables and files so you can protect sensitive content such as passwords or
keys". It works on two sizes of content:

- An **encrypted variable** is one value inside an otherwise readable file, made with
  `ansible-vault encrypt_string`; it is decrypted only when a task needs it.
- An **encrypted file** is a whole file, such as `group_vars/routers/vault`, decrypted whenever it is loaded.

An encrypted value looks like this (the status token of `ans-play-vault`; the hexadecimal lines are cut short):

```text
status_token: !vault |
          $ANSIBLE_VAULT;1.2;AES256;lab
          33363966306334663436323666323932343031353936393530303761626635306638313361303831
          ...
```

The `!vault` tag marks it; the header names the format, the cipher, and here a **vault ID** label, `lab`,
which says which password opens it. You give the passwords when you run the playbook, typed at a prompt or
read from a file kept outside the repository (`--vault-id lab@<file>`). Labels are only hints: the password
with the matching label is tried first, then the others in the order given.

The documentation's tip for keeping things findable: put every variable in a readable `vars` file, point the
secret ones at `vault_`-prefixed names (`router_password: "{{ vault_router_password }}"`), and encrypt only the `vault` file.

Vault has a limit, stated in capitals in its documentation: it "ONLY protects 'data at rest'". Once a value is
decrypted for a run, "play and plugin authors are responsible for avoiding any secret disclosure". Two places
it can leak:

- **The run's output.** In verbose mode (`-v`) Ansible shows each task's results and the arguments given to
  it, password included. `no_log: true` on that task hides them. It can go on a whole play, though the
  documentation's frequently asked questions warn that this makes the play "somewhat difficult to debug". And
  it does not hide data from `ANSIBLE_DEBUG` output, which debugs Ansible itself.
- **The managed node.** A vaulted file copied with `copy` or `template` is written on the target decrypted.
  That is usually the point (the service needs to read it), so the file's owner and mode matter.

```show
title: A router password from the repository to the run
text: Follow one secret from the repository to a task's output, with and without no_log.
simplifies: "From ans-play-vault after its Task 3. The task is a throwaway debug of r1's password, written only to show what -v prints; the TASK header lines and the recap are left out. The password is that lab's test value."
scene: {type: terminal, host: "root@ctl: /root/ans", prompt: "#", from: "throwaway in ans-play-vault, ansible-core 2.19.11 (Dec 21)"}
simulate:
  - caption: "The repository holds group_vars/routers/vault.yml encrypted. Anyone with a clone sees only the vault header, with the ID net, and hexadecimal text."
    run:
      cmd: head -1 group_vars/routers/vault.yml
      out: "$ANSIBLE_VAULT;1.2;AES256;net"
      hl: {"AES256;net": info}
  - caption: "The password files are outside the repository, in ~/.ansible/vault; ansible.cfg says which ID each one opens. The controller decrypts the file for the run."
    run:
      cmd: grep vault_identity_list ansible.cfg
      out: "vault_identity_list = lab@~/.ansible/vault/lab, net@~/.ansible/vault/net"
      hl: {"net@~/.ansible/vault/net": info}
  - caption: "A task uses the password, and the run has -v. Without no_log, the task's result is printed, password included: it is now in the output, and in any log of it."
    run:
      cmd: ansible-playbook pw.yml -v
      out: |
        ok: [r1] => {
            "msg": "frr-lab-pw"
        }
      hl: {"frr-lab-pw": bad}
  - caption: "With no_log: true on the task, the same run reports the task without its details. The secret stays encrypted at rest and out of the output."
    run:
      cmd: ansible-playbook pw.yml -v
      out: |
        ok: [r1] => {"censored": "the output has been hidden due to the fact that 'no_log: true' was …"}
      hl: {"censored": ok}
```
```quiz
question: "A playbook templates a database configuration from a Vault-encrypted variable onto web1. What is in the file on web1?"
choices:
  - text: "The password in plain text: Vault protects data at rest in the repository, and the template writes the decrypted value"
    correct: true
    why: "Vault decrypts for the run; what a task writes to the managed node is the decrypted content, so the file's owner and mode must protect it."
  - text: "The encrypted $ANSIBLE_VAULT block, which the service decrypts itself"
    why: "The service doesn't know the vault password; the template module writes the value as Ansible decrypted it."
  - text: "Nothing: Ansible refuses to template a vaulted value"
    why: "Using vaulted values in templates is normal; Vault's job ends when the content is decrypted for use."
```

<details class="deeper"><summary>Going deeper: what is inside a vault block</summary>

An encrypted value looks like noise, and that is the point. It is still worth knowing what the noise is
made of, because it explains why a weak vault password is the real risk, and why a Git diff of a vault
file tells a reviewer nothing.

**The header.** Ansible's guide on using encrypted content documents the format. The first line has
fields separated by `;`:

| Field | In `$ANSIBLE_VAULT;1.2;AES256;lab` | What the guide says |
|---|---|---|
| format id | `$ANSIBLE_VAULT` | "the only valid format ID" |
| version | `1.2` | "1.1", or "1.2" "if a labeled vault ID is supplied" |
| cipher | `AES256` | "the only supported cipher algorithm" |
| vault ID label | `lab` | optional, the label from `--vault-id` |

**From a password to a key.** A vault password is something a person types, and people type short,
guessable things. An encryption key must be long and random-looking. So Ansible doesn't use the password
as the key. It runs a **Password-Based Key Derivation Function 2 (PBKDF2)** over the password and an extra value
called a *salt*, which is stored with the ciphertext, with "10000 iterations" of the Secure Hash Algorithm (SHA) function SHA256. Out
come 80 bytes, cut into three pieces:

- the first 32 bytes: the key for the cipher;
- the next 32 bytes: the key for the integrity check;
- the last 16 bytes: the cipher's **initialization vector (IV)**, its starting value.

The many iterations are deliberate. They make each guess at the password slow to test, so an attacker
who has a copy of the repository can't try millions of guesses cheaply. They don't make a bad password
safe: a password that is in a list of common passwords will still be found. A long, random vault
password, kept in a file outside the repository as `ans-play-vault` does, is what really protects the
data.

**The cipher and the check.** The data is encrypted with the Advanced Encryption Standard (AES), the
256-bit version, as a stream cipher in counter mode, padded to the cipher's block size. Then a
Hash-based Message Authentication Code (HMAC) is computed over the ciphertext with the second key. An HMAC
is a checksum that only someone with the key can compute, so it ties the ciphertext to the password: a
wrong password gives different keys, and the stored HMAC no longer matches the one Ansible computes.

**The payload.** Below the header are hexadecimal lines: the salt, the HMAC and the ciphertext, each
written as hexadecimal text. That is why a vault block is made only of the digits 0–9 and the letters
a–f, as the example in the main text shows.

**What this means day to day.**

- A diff of a vault file in a pull request is only hexadecimal lines changing. The reviewer can see that
  *something* in the secrets changed, not what. Keeping the readable `vars` file next to the `vault`
  file, with the `vault_` names the main text describes, means the diff at least shows which secret a
  change was about.
- `ansible-vault view` shows the decrypted content without editing it. `ansible-vault edit` "decrypts the
  file to a temporary file, allows you to edit the content, then saves and re-encrypts the content and
  removes the temporary file when you close the editor".
- `ansible-vault rekey` changes the password: it "will ask for the original password and also the new
  password", and it can rekey several files at once. Rekeying protects future clones. Every old commit
  still holds the old ciphertext, which the old password still opens, so a leaked vault password means
  the secrets themselves must be changed too, not just the vault password.

**Where Vault came from.** Ansible Vault arrived in Ansible 1.5, released on 28 February 2014, which listed it as "a framework
for encrypting your playbooks and variable files"
([Ansible 1.x changelog](https://github.com/ansible/ansible/blob/stable-1.9/CHANGELOG.md)).

</details>

## Testing a playbook before it touches production

A playbook is code, so it can be tested like code, in layers that each catch a different mistake. The idea is
to fail early and cheaply, before the change reaches a machine that matters.

1. **Syntax.** `ansible-playbook --syntax-check` reads the playbook without running it.
2. **Lint.** ansible-lint is "a command-line tool for linting playbooks, roles and collections"; it aims to
   "promote proven practices, patterns and behaviors".
   - Its rules come in profiles that build on each other, from `min` ("Ansible can load content") through
     `basic`, `moderate`, `safety` and `shared` to `production`.
   - The `basic` profile already runs `yaml` (style, through yamllint) and `name`; `safety` adds
     `risky-file-permissions`; `production` adds `fqcn`.
3. **Check mode and diff.** `--check --diff` shows what each task would change, without changing it
   (`auto-iac-idempotence` teaches it). It is "just a simulation", with two blind spots: "modules that do not
   support check mode report nothing and do nothing", and tasks that decide from an earlier task's
   registered result can't be judged, because that earlier task didn't really run.
4. **Assert after the change.** `ansible.builtin.assert` "asserts that given expressions are true": its
   `that:` takes conditions written like `when:`, and `fail_msg` says what was wrong. Placed after the real
   change, it tests the result instead of the intent: the service answers on the right port, the route is in
   the table. Ansible "is a fail-fast system", so a failing assert stops the play.

The documentation's testing advice ties them together: "use the same playbook all the time with embedded
tests", in development, on a staging copy that "simulates production", and then in production.
`ans-play-testing` builds this for the web servers: lint, a preview, then a playbook of assert tasks.

```show
title: Three layers, three kinds of mistake
text: "Three changes from ans-play-testing go through the layers. Watch which layer stops each one."
simplifies: "The outputs are ans-play-testing's own, trimmed to their key lines; srv2 prints the same as srv1. A syntax check, the fourth layer, isn't shown."
scene:
  - {type: terminal, host: "root@ctl: /root/ans", prompt: "#", from: "ans-play-testing, ansible-core 2.19.11 and ansible-lint 25.2.1 on ctl"}
  - {type: table}
tables:
  "stopped by":
    columns: [change, layer that saw it]
    rows: []
simulate:
  - caption: "A task calls the shell module by its short name. Lint's fqcn rule stops it before anything runs."
    run:
      cmd: ansible-lint
      out: |
        fqcn[action-core]: Use FQCN for builtin module actions (shell).
        maintenance.yml:6:5 Use `ansible.builtin.shell` or `ansible.legacy.shell` instead.
      hl: {"fqcn[action-core]": bad}
    tables: {"stopped by": {set: [["short module name", "lint (ansible-lint)"]]}}
  - caption: "A template edit changes the home page's heading. Check mode with --diff shows the line it would change, before anything is applied, so a reviewer can decide."
    run:
      cmd: ansible-playbook site.yml --check --diff
      out: |
        TASK [The home page] ***********************************************************
        -<h1>Lab web</h1>
        +<h1>Lab web, managed by Ansible</h1>
        changed: [srv2]
      hl: {"+<h1>Lab web, managed by Ansible</h1>": warn}
    tables: {"stopped by": {set: [["template edit", "check mode (--check --diff)"]]}}
  - caption: "A title the servers don't serve passes lint and check mode. Only the assert after the change, testing the real page, fails, with its fail_msg, and the play stops."
    run:
      cmd: ansible-playbook verify.yml -e site_title=Wrong
      out: |
        [ERROR]: Task failed: Action failed: srv1 doesn't serve 'Wrong' on port 8080
        srv1                       : ok=1    changed=0    unreachable=0    failed=1    skipped=0
      hl: {"doesn't serve 'Wrong'": bad, "failed=1": bad}
    tables: {"stopped by": {set: [["wrong title", "assert after the change"]]}}
  - caption: "Each layer caught what it could see: lint the code, check mode the intended change, the assert the result. A good pipeline runs all of them."
    mark: {"stopped by": {"short module name": ok, "template edit": ok, "wrong title": ok}}
```
```quiz
question: "A playbook passes ansible-lint at the production profile and shows the expected diff in check mode. Then the real run leaves the service unable to start. Which test would have caught it?"
choices:
  - text: "An assert task after the change that tests the service, for example that it answers on its port"
    correct: true
    why: "Lint reads the code and check mode predicts the change; only a test after the real change sees whether the result works."
  - text: "Running check mode twice"
    why: "Check mode is a simulation of the change; repeating it predicts the same thing and still doesn't start the service."
  - text: "A stricter lint profile"
    why: "Lint checks practices in the code; it can't know whether the service starts with the new settings."
```

<details class="deeper"><summary>Going deeper: making command tasks honest</summary>

Most of what makes Ansible testable rests on one promise: a module looks first and reports `changed` only
when it really changed something. Check mode relies on it, and so does a second run that says
`changed=0`. The `command` and `shell` modules can't keep that promise by themselves, and they are where
most tests go quietly wrong.

**Why command can't tell.** `ansible.builtin.command` runs whatever program you give it. Ansible has no
idea whether `id webadmin` only reads or `useradd webadmin` writes. `ans-play-linux-hosts` shows the
result: an ad-hoc `command` that only reads still prints `CHANGED`, because Ansible "can't know whether a
command changed anything, so it assumes it did". ansible-lint's `no-changed-when` rule exists for this.
It "checks that tasks return changes to results or conditions", and names the "shell and command
modules, which run arbitrary commands" as the usual cases. It belongs to the `shared` profile, so it runs
under `shared` and `production`; `ans-play-testing` shows it flagging a `find` command.

**Three ways to tell Ansible the truth.**

- `changed_when:` with a condition. For a read-only command, `changed_when: false`. For a command whose
  output or return code says what happened, register the result and test it. The error-handling guide's
  own example reports changed "when the return code is not equal to 2", with
  `changed_when: "bass_result.rc != 2"`.
- `creates:` or `removes:`, a file whose presence decides whether to run at all. With `creates`, "if a
  matching file already exists, this step will not be run". A command that builds something once, and
  leaves a file behind, becomes safe to repeat.
- **A real module instead.** ansible-lint's `command-instead-of-module` rule, in the `basic` profile,
  points at commands that a module already does. Its own example is `command: apt-get update`, replaced by
  the `apt` module with `update_cache: true`; such modules, it says, "provide better messaging and usually
  have additional features like the ability to retry".

`failed_when:` is the same idea for failure. A program can exit with status 0 and still have failed, or
exit non-zero for a harmless reason. The guide's example fails the task when the output contains a word:
`failed_when: "'FAILED' in command_result.stderr"`. One detail trips people: a list of several
`failed_when` conditions is "joined with an implicit `and`", so to fail on *any* of them you write one
condition with `or`.

**Command and shell in check mode.** Here is the test gap that surprises people most. In check mode,
`command` can only predict anything when it has `creates` or `removes`; the module documentation says
that without them, "the task will return `changed=False`", and the command doesn't run. So a check-mode
run of a playbook full of bare commands reports that nothing would change, even if every one of those
commands would change the server. Check mode didn't lie on purpose; it just had nothing to look at.

Two task keywords control this by hand. `check_mode: false` on a task makes it run for real even during
`--check`, which is right for a read-only command whose output later tasks need. `check_mode: true` makes
a task always run in check mode. And the variable `ansible_check_mode`, "set to `True` when Ansible runs
in check mode", lets a task skip itself with `when: not ansible_check_mode`.

**diff and secrets.** `--diff` shows the lines a task would change, and that includes lines from a
template filled with a vaulted password. The check-mode guide says: "Because the `--diff` option can reveal
sensitive information, you can disable it for a task by specifying `diff: false`". It is the diff-mode
partner of `no_log`. The same guide notes that diff mode "produces a large amount of output, so it is best
used when checking a single host at a time".

**Shell only when you need it.** `command` doesn't run through a shell: "The command(s) will not be
processed through the shell", so pipes, redirections and shell variables don't work in it. That is
a feature. The module notes call it "more secure to use the ansible.builtin.command module when
possible". Use `shell` only when you need a pipe or a redirection, and then mind one more trap. A pipeline can
succeed even when its first command failed. Lint's `risky-shell-pipe` rule, in the `safety` profile, asks
for the bash `pipefail` option, which "ensures that
tasks fail as expected if the first command fails".

**The layers of testing.** The layers arrived at different times and from different people. Check mode is almost as old as
Ansible: release 1.1, of 2 April 2013, "added --check option for "dry run" mode"
([Ansible 1.x changelog](https://github.com/ansible/ansible/blob/stable-1.9/CHANGELOG.md)).

ansible-lint came later and from outside: until 26 September 2018 it was not an official Ansible project. That day
Ansible announced it was "adopting molecule and ansible-lint as official Red Hat Ansible projects", and
thanked "Will Thames, the maintainer of ansible-lint, for his contributions"
([Ansible forum announcement, 2018](https://forum.ansible.com/t/ansible-to-adopt-molecule-and-ansible-lint-projects/28657)).
The testing lab tells the story of the word lint itself.

</details>

```quiz
question: "A playbook's only change to a server is ansible.builtin.command: /usr/local/bin/rotate-keys, with no creates, removes or check_mode keyword. You run it with --check. What does the task report?"
choices:
  - text: "changed=False, and the command doesn't run: without creates or removes, command has nothing to predict from in check mode"
    correct: true
    why: "The module documentation says that in check mode, without creates or removes, the task returns changed=False. So a clean check-mode run says nothing about bare commands."
  - text: "changed, because command always reports changed"
    why: "That is what a normal run reports. In check mode the command isn't run at all, so it can't report a change."
  - text: "The command runs, because check mode only applies to modules that support it"
    why: "Only check_mode: false on the task would make it run for real during --check."
```

## Where auto-iac stopped and this module starts

| Topic | `auto-iac` taught | This module adds |
|---|---|---|
| Targets | three FRR routers, as Linux hosts over SSH | Linux servers: users, packages, a systemd service, a configuration file with a handler (`ans-play-linux-hosts`); vendor collections on FRR and SR Linux (`ans-play-network`) |
| Modules | ansible-core's built-in modules only | collections, FQCNs, pinned versions, reading what is installed (`ans-play-collections`) |
| Variables | `group_vars`, `host_vars`, role defaults | the whole precedence order and how to find the winner (`ans-reading-precedence`) |
| Secrets | a pointer to `ansible-vault` in a Security lens | Vault files and variables, vault IDs, `no_log` (`ans-play-vault`) |
| Testing | check mode, diff mode, drift, FRR's own parser in a pipeline | ansible-lint, assert as a post-check (`ans-play-testing`) |

```show
title: "Where auto-iac stopped, topic by topic"
text: "The table above as two rows: what you already did in auto-iac, and what this module adds."
simplifies: "One short phrase per cell; the table has the labs."
scene:
  type: lanes
  lanes: [{iac: auto-iac}, {ans: this module}]
  slots: [{tgt: targets}, {mod: modules}, {var: variables}, {sec: secrets}, {test: testing}]
simulate:
  - caption: "auto-iac managed three FRR routers as Linux hosts. This module adds Linux servers, and vendor collections for FRR and SR Linux."
    pins: {now: tgt}
    mark: {iac.tgt: {text: 3 FRR routers, tone: muted}, ans.tgt: {text: "servers, vendor modules", tone: info}}
  - caption: "Built-in modules only, then collections with full names and pinned versions."
    pins: {now: mod}
    mark: {iac.mod: {text: built-in only, tone: muted}, ans.mod: {text: "collections, FQCNs", tone: info}}
  - caption: "group_vars, host_vars and role defaults, then the whole precedence order."
    pins: {now: var}
    mark: {iac.var: {text: three places, tone: muted}, ans.var: {text: the whole order, tone: info}}
  - caption: "A pointer to ansible-vault, then Vault files, vault IDs and no_log."
    pins: {now: sec}
    mark: {iac.sec: {text: a pointer, tone: muted}, ans.sec: {text: "Vault, no_log", tone: info}}
  - caption: "Check mode, diff and drift, then ansible-lint and assert post-checks."
    pins: {now: test}
    mark: {iac.test: {text: "check, diff, drift", tone: muted}, ans.test: {text: "lint, assert, test node", tone: info}}
```

```quiz
question: "A colleague finished every auto-iac lab. Which of these will be new to them in this module?"
choices:
  - text: "Vault files and variables, vault IDs and no_log, taught in ans-play-vault"
    correct: true
    why: "auto-iac only pointed to ansible-vault in a Security lens; this module teaches Vault and no_log hands on."
  - text: "group_vars and host_vars files"
    why: "auto-iac-templates already taught them; this module adds the whole precedence order on top."
  - text: "Check mode and diff mode"
    why: "auto-iac-idempotence taught them, with drift; this module adds ansible-lint and assert post-checks."
```

## Summary

- Ansible pushes by default: the control node connects to each managed node, does the work and shows the result. With pull, each node fetches the playbooks and runs them itself, which suits machines the controller can't reach.
- Ansible is agentless. A Linux server needs only a login over SSH and Python: the module is copied there, run and removed.
- Most routers can't run Python, so their modules run on the control node and talk to the device through a connection plugin.
- A module checks the state first and acts only on a difference. That is why a second run of the same task changes nothing.
- Collections carry their own versions. A fully qualified name says which collection a module comes from, and a pinned version says which release of it runs.
- When a variable is set in several places, a fixed order of 22 levels decides. The more specific place wins, and extra vars on the command line always win.
- Ansible Vault protects a secret while it is stored, not once it is decrypted. Hiding a task's details keeps the secret out of the run's output.
- Lint, check mode with diff, and assert tasks each catch a different kind of mistake, so a playbook is tested with all of them.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Control node | the machine you run Ansible from; in the labs, the controller | Concepts for this lesson |
| Push and pull | the control node connecting out to each node, or each node fetching the playbooks and running them itself | Push and pull |
| Agentless | no Ansible program is installed or left running on the managed machines | Agentless: what runs where when a task runs |
| Idempotent | safe to repeat: a second run of the same task changes nothing | Concepts for this lesson |
| Connection plugin | the part that lets a module on the controller talk to a device, for example over its command line or its API | Agentless: what runs where when a task runs |
| Collection | a named bundle of modules, roles and plugins with its own version | Modules, collections and fully qualified names |
| Fully Qualified Collection Name (FQCN) | a module's full name, collection first | Modules, collections and fully qualified names |
| Semantic versioning | three version numbers, major, minor and patch, where a new major number may break what worked before | Modules, collections and fully qualified names |
| Variable precedence | the fixed order that decides which value wins when a variable is set in more than one place | Where a variable's value comes from |
| Vault ID | the label in an encrypted value's header that says which password opens it | Secrets: Ansible Vault and no_log |
| Check mode | a run that reports what would change without changing it | Testing a playbook before it touches production |
| Assert | a task that fails the play when a stated condition is not true | Testing a playbook before it touches production |

## Check your understanding

1. Your controller can reach every server, and you want to see each change as it happens. Push or pull, and
   why?

   <details class="deeper"><summary>Answer</summary>

   Push: the controller connects to each server and shows every host's result on your screen as the run goes.
   Pull would leave the results in each server's own log.

   </details>

2. Why does a task against a Linux server need Python on the server, while a task against SR Linux through
   `nokia.srlinux` doesn't?

   <details class="deeper"><summary>Answer</summary>

   With the default SSH connection the module is copied to the server and run by its Python. Network modules
   run on the control node and talk to the device, here through the httpapi connection and SR Linux's
   JSON-RPC interface.

   </details>

3. `ansible-galaxy collection list` shows `community.general` twice, in two directories, at two versions.
   What do you check next, and how do you stop it happening again?

   <details class="deeper"><summary>Answer</summary>

   Which copy the run used and which one the team tested; then remove the stray copy and install collections
   only from a requirements file with pinned versions, so every controller has the same one.

   </details>

4. `group_vars/webservers.yml` sets `web_port: 8080` and `host_vars/web2.yml` sets `web_port: 8081`. You run
   the playbook with `-e web_port=9000`. What does each server get?

   <details class="deeper"><summary>Answer</summary>

   Both get 9000: extra vars always win. Without the `-e`, web1 gets 8080 from its group and web2 gets 8081,
   because host variables override group variables.

   </details>

5. The router password is Vault-encrypted in the repository. Name one way it can still leak during a run,
   and the setting that prevents it.

   <details class="deeper"><summary>Answer</summary>

   A task that uses it shows it in verbose mode, among the task's arguments and results. `no_log: true` on
   that task hides them; Vault itself only protects the data at rest.

   </details>

## Where you'll see this

- `ans-reading-precedence`: the precedence order in depth, and how to find which value a host got.
- `ans-play-linux-hosts`: two Linux servers managed by push over SSH: users, packages, a service, a handler.
- `ans-play-collections`: FQCNs, the installed collections and their versions.
- `ans-play-vault`: Vault files and variables, vault IDs, `no_log`.
- `ans-play-testing`: ansible-lint, check mode with diff, assert tasks as a post-check.
- `ans-play-network`: the same change on FRR and SR Linux through vendor collections.
- `ans-troubleshooting`: tickets with hidden faults in playbooks, variables and collections.
- `auto-iac-inventory`, `auto-iac-templates`, `auto-iac-idempotence`, `auto-iac-roles`: Ansible on FRR routers
  in `auto-iac-intro`, the module before this one.
- `baseline-scan-remediate` (Cybersecurity): OpenSCAP writes an Ansible playbook that fixes a server's failed
  hardening rules, and you read it before you run it.

## Reference

- Michael DeHaan, [Ansible README.md at commit 288ce6b](https://github.com/ansible/ansible/blob/288ce6b32e3768659f5320214de9eafed8238ddf/README.md), 23 February 2012, the day of the first commit, ["Genesis."](https://github.com/ansible/ansible/commit/f31421576b00f0b167cdbe61217c31c21a41ac02): "extra-simple Python API for doing 'remote things' over SSH"; Func "aspired to avoid using SSH and have it's own daemon infrastructure"; the principles: dead simple setup, no server or client daemons, no additional software on client boxes, modules transferred, run and not left active (agentless; Introduction).
- Ben Rometsch, ["How Ansible got started and grew"](https://opensource.com/article/21/2/ansible-origin-story), Opensource.com 2021, an interview with DeHaan: Func filled gaps between bare-metal provisioning and configuration management (Introduction).
- [Ansible (software)](https://en.wikipedia.org/wiki/Ansible_(software)), Wikipedia: the name from Ursula K. Le Guin's 1966 novel Rocannon's World (citing Bernardo and Murphy, Ursula K. Le Guin: A Critical Companion, Greenwood Press, 2006); AnsibleWorks, Inc., later Ansible, Inc., founded in 2013 by DeHaan, Timothy Gerla and Saïd Ziouani (citing Ansible, Inc.'s about pages) (Introduction).
- Red Hat, ["Red Hat to Acquire IT Automation and DevOps Leader Ansible"](https://www.redhat.com/en/about/press-releases/red-hat-acquire-it-automation-and-devops-leader-ansible), press release, 16 October 2015: the definitive agreement, "simple and agentless approach" (Introduction).
- [Ansible 1.x changelog](https://github.com/ansible/ansible/blob/stable-1.9/CHANGELOG.md), stable-1.9 branch: 1.1 (2 April 2013) "--check option for "dry run" mode"; 1.2.1 (4 July 2013) the "smart" connection default with ControlPersist; 1.5 (28 February 2014) ansible-vault (Going deeper: what lands on the server; what is inside a vault block; making command tasks honest).
- [Frequently asked questions: reusing connections](https://docs.ansible.com/ansible/latest/reference_appendices/faq.html): Paramiko against the OpenSSH connection type (agentless).
- [Ansible 2.10 porting guide](https://docs.ansible.com/ansible/latest/porting_guides/porting_guide_2.10.html): plugins and modules migrated to collections in 2.10; Ansible in two parts since 2.10 (collections).
- Rick Elrod, [New release: ansible-base 2.10.0](https://forum.ansible.com/t/new-release-ansible-base-2-10-0/33609), Ansible forum, 13 August 2020: the split decouples engine releases from content releases (collections).
- [Ansible glossary, Collection](https://docs.ansible.com/ansible/latest/reference_appendices/glossary.html): collections release independently so features reach users sooner (collections).
- Jeff Geerling, ["Notes from the AnsibleFest Atlanta 2019 Ansible Contributor Summit"](https://www.jeffgeerling.com/blog/2019/notes-ansiblefest-atlanta-2019-ansible-contributor-summit/), 24 September 2019: the growing backlog, why collections start with modules and plug-ins (Going deeper: two version numbers).
- Tom Preston-Werner, [Semantic Versioning 2.0.0](https://semver.org/): the meaning of the major, minor and patch numbers, "dependency hell", the specification's author (collections; Going deeper: two version numbers).
- Tim Appnel, [announcement that Ansible adopts Molecule and ansible-lint](https://forum.ansible.com/t/ansible-to-adopt-molecule-and-ansible-lint-projects/28657), Ansible forum, 26 September 2018: ansible-lint and Molecule become official projects; thanks to Will Thames, ansible-lint's maintainer (Going deeper: making command tasks honest).
- [Ansible concepts](https://docs.ansible.com/ansible/latest/getting_started/basic_concepts.html): control node, managed nodes, inventory, playbooks, plays, tasks, handlers, modules ("copies to and executes on each managed node (when needed)"), plugins, collections (Concepts).
- [Introduction to Ansible](https://docs.ansible.com/ansible/latest/getting_started/introduction.html): agent-less architecture, "SSH with existing OS credentials", desired state (agentless); the common use cases, idempotence, "a large range of operating systems, cloud platforms, and network devices" (Introduction).
- [Collection index](https://docs.ansible.com/ansible/latest/collections/index.html): the collection namespaces, among them `cisco`, `arista`, `junipernetworks`, `amazon`, `azure`, `google` and `vmware` (Introduction).
- [Red Hat Ansible Automation Platform](https://docs.ansible.com/ansible/latest/reference_appendices/tower.html), Ansible documentation: a controller with a web console and REST API, role-based access control, securely stored credentials (Introduction).
- [ansible-pull](https://docs.ansible.com/ansible/latest/cli/ansible-pull.html): pulls playbooks from a version-control repository and runs them on the host, via cron; "inverts the default push architecture" (push and pull); the playbook search by FQDN, host name and `local.yml`, `-U`, `-C`, `-d`, `--full`, `--clean`, `--only-if-changed`, `--sleep`, "near-limitless scaling potential" (Going deeper: how ansible-pull decides).
- [Installing Ansible: control and managed node requirements](https://docs.ansible.com/ansible/latest/installation_guide/intro_installation.html): ansible-core against the ansible package; Python and an SSH user with a shell on managed nodes (agentless; collections).
- [Creating and running your first playbook / Ansible playbooks](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_intro.html): task order across hosts; modules check the desired state first; verification options `--check`, `--diff`, `--syntax-check` (agentless; testing).
- [Ansible module architecture: program flow and AnsiballZ](https://docs.ansible.com/ansible/latest/dev_guide/developing_program_flow_modules.html): the zip of the module and its `module_utils`, Base64 and the wrapper script, the temporary directory, JSON on stdout, the normal action plugin, action plugins "always execute on the control node", pipelining through stdin for Python modules (Going deeper: what lands on the server).
- [Controlling playbook execution: strategies and more](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_strategies.html): the linear default "using 5 forks", the `free` strategy, `serial` as a number, a percentage and a list, `throttle`, `run_once`, `order` (Going deeper: forks, strategies and rolling changes).
- [Error handling in playbooks](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_error_handling.html): a failed host stops while the play continues, `UNREACHABLE` hosts removed, `max_fail_percentage` (exceeded, not reached), `any_errors_fatal`, `changed_when` and its `rc != 2` example, `failed_when` with an implicit `and` (Going deeper: forks; making command tasks honest).
- [How network automation is different](https://docs.ansible.com/ansible/latest/network/getting_started/network_differences.html): network modules run on the control node; `network_cli`, `netconf`, `httpapi` and what each speaks; persistent connections and `network_os`, `ansible_connection: local` deprecated, `become_method: enable`, backup files on the control node (agentless; Going deeper: persistent connections).
- [Network debug and troubleshooting guide](https://docs.ansible.com/ansible/latest/network/user_guide/network_debug_troubleshooting.html): `ansible-connection`, sockets in `~/.ansible/pc`, the 30-second connect and command timeouts, "command timeout triggered", `ansible_command_timeout`, logging off by default and plain-text passwords in the log (Going deeper: persistent connections).
- [Using collections in a playbook](https://docs.ansible.com/ansible/latest/collections_guide/collections_using_playbooks.html): FQCNs, the `collections` keyword as a search path, roles don't inherit it, FQCN still needed for filters, lookups and tests, "we recommend you always use FQCN" (collections).
- [Installing collections](https://docs.ansible.com/ansible/latest/collections_guide/collections_installing.html): version range identifiers, "the most recent version that meets the range", installing from a tarball, `requirements.yml` and its keys and types, range identifiers separated by commas, "only have one version of a collection installed at a time", `--keyring` signature checks, the default install path (collections; Going deeper: requirements files).
- [Verifying collections](https://docs.ansible.com/ansible/latest/collections_guide/collections_verifying.html): `ansible-galaxy collection verify` compares the installed content with the server, lists altered files, `--offline` with saved signature data, dependencies not verified (Going deeper: requirements files).
- [Listing collections](https://docs.ansible.com/ansible/latest/collections_guide/collections_listing.html): every collection on the search paths with its path and version; the example with one collection in two paths (collections).
- [Collection galaxy.yml format](https://docs.ansible.com/ansible/latest/dev_guide/collections_galaxy_meta.html): `version` "must be compatible with semantic versioning", `dependencies` with version ranges (collections).
- [Release and maintenance](https://docs.ansible.com/ansible/latest/reference_appendices/release_and_maintenance.html): the `ansible` package to ansible-core table (11 on 2.18, 12 on 2.19, 13 on 2.20), ansible-core majors about every 6 months in May and November, the package's semantic versioning and breaking changes in majors (Going deeper: two version numbers).
- [Ansible configuration settings](https://docs.ansible.com/ansible/latest/reference_appendices/config.html): `COLLECTIONS_PATHS` and its default, `COLLECTIONS_SCAN_SYS_PATH`, `DEFAULT_VAULT_PASSWORD_FILE`; `ANSIBLE_PIPELINING` (off by default, `requiretty`, disabled by keep remote files), `DEFAULT_KEEP_REMOTE_FILES`, `DEFAULT_FORKS` 5, `DEFAULT_STRATEGY` linear, `INTERPRETER_PYTHON` auto, `PERSISTENT_CONNECT_TIMEOUT` and `PERSISTENT_COMMAND_TIMEOUT` 30 (collections; secrets; Going deeper folds).
- [Using variables: variable precedence](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_variables.html#understanding-variable-precedence): the 22 levels, extra vars "always win", child groups over parents, host over group (variables).
- [How to build your inventory: how variables are merged](https://docs.ansible.com/ansible/latest/inventory_guide/intro_inventory.html): "merges and flattens variables to the specific host" (variables).
- [Protecting sensitive data with Ansible Vault](https://docs.ansible.com/ansible/latest/vault_guide/vault.html): what Vault encrypts; "ONLY protects 'data at rest'"; authors' responsibility once decrypted (secrets).
- [Encrypting content with Ansible Vault](https://docs.ansible.com/ansible/latest/vault_guide/vault_encrypting_content.html): encrypted variables against encrypted files, `encrypt_string`, the `!vault` tag, the `$ANSIBLE_VAULT;1.1;AES256` and `1.2` headers with a vault ID label; `ansible-vault view`, `edit` and `rekey` (secrets; Going deeper: inside a vault block).
- [Using encrypted variables and files](https://docs.ansible.com/ansible/latest/vault_guide/vault_using_encrypted_content.html): `--vault-id label@source`, labels as hints, the matching label tried first, files written decrypted on the target by `copy` and `template`; the format of vault files: header fields, PBKDF2 with 10000 iterations of SHA256, the 32-, 32- and 16-byte keys and IV, AES in counter mode, the HMAC, the hexlified salt, HMAC and ciphertext (secrets; Going deeper: inside a vault block).
- [General tips: keep vaulted variables safely visible](https://docs.ansible.com/ansible/latest/tips_tricks/ansible_tips_tricks.html): the `vars` and `vault` files and the `vault_` prefix; testing in staging (secrets; testing).
- [Logging Ansible output](https://docs.ansible.com/ansible/latest/reference_appendices/logging.html) and [Frequently asked questions: how do I keep secret data in my playbook?](https://docs.ansible.com/ansible/latest/reference_appendices/faq.html): `no_log: true`, on a task or a play, and what it doesn't cover (`ANSIBLE_DEBUG`, debugging output) (secrets).
- [Validating tasks: check mode and diff mode](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_checkmode.html): "just a simulation", modules without check-mode support "report nothing and do nothing", tasks that depend on registered variables; `check_mode: true` and `false` on a task, `ansible_check_mode`, `diff: false` for sensitive output, diff mode best on one host (testing; Going deeper: making command tasks honest).
- [ansible.builtin.assert](https://docs.ansible.com/ansible/latest/collections/ansible/builtin/assert_module.html): `that`, `fail_msg`, `success_msg` (testing).
- [ansible.builtin.command](https://docs.ansible.com/ansible/latest/collections/ansible/builtin/command_module.html): not processed through the shell, "more secure" than `shell`, `creates` and `removes`, check mode returns `changed=False` without them (Going deeper: making command tasks honest).
- [Testing strategies](https://docs.ansible.com/ansible/latest/reference_appendices/test_strategies.html): "a fail-fast system", the assert module, check mode as a test layer, the same playbook with embedded tests in development, staging and production (testing).
- [Ansible Lint documentation](https://docs.ansible.com/projects/lint/), [profiles](https://docs.ansible.com/projects/lint/profiles/) and [the fqcn rule](https://docs.ansible.com/projects/lint/rules/fqcn/): what ansible-lint checks, the six profiles and which rules each adds, why FQCNs; `ansible.builtin` against `ansible.legacy` and local overrides, the `fqcn[action-core]`, `fqcn[action]` and `fqcn[keyword]` parts (collections; testing; Going deeper: two version numbers).
- Ansible Lint rules [no-changed-when](https://docs.ansible.com/projects/lint/rules/no-changed-when/), [command-instead-of-module](https://docs.ansible.com/projects/lint/rules/command-instead-of-module/) and [risky-shell-pipe](https://docs.ansible.com/projects/lint/rules/risky-shell-pipe/): commands that don't detect change, the `apt-get update` example and "the ability to retry", `pipefail` (Going deeper: making command tasks honest).
- [Nokia SR Linux Ansible collection](https://learn.srlinux.dev/ansible/collection/): `nokia.srlinux` uses `ansible.netcommon.httpapi` and SR Linux's JSON-RPC interface; its modules `get`, `config`, `validate`, `cli` (agentless).
- [frr.frr collection](https://github.com/ansible-collections/frr.frr): an Ansible collection for FRR with `network_cli` connections and a cliconf plug-in (agentless).
