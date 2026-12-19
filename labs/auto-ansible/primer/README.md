# How Ansible works, and what this module adds

## Before you start

This module starts where the Networking course's Ansible labs stopped, and doesn't teach them again. They
are the recommended way in, and this lesson's Concepts section gives enough to follow without them:

- `auto-iac-inventory`: an inventory of routers, ad-hoc commands and facts.
- `auto-iac-templates`: `group_vars` and `host_vars`, Jinja2 templates, pushing a configuration to FRRouting (FRR).
- `auto-iac-idempotence`: "ok" against "changed", check mode and diff mode, handlers, drift.
- `auto-iac-roles`: a role, and one file that describes the whole fabric.

Two lessons of this subject help too: `py-reading-data-formats` (YAML and Jinja2, the formats every playbook
is written in) and `gitops-primer` (the repository and review process this module's playbooks live in).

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
  plug-ins, such as `ansible.posix` or `nokia.srlinux`.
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
decides to, and the driver reports back what each shop got. In the second, each shop orders from a catalogue
on its own schedule and keeps its own receipts. Neither is wrong; they suit different shops.

Ansible's default is the van: **push**. You run `ansible-playbook` on the control node; it connects out to
each managed node, does the work, and prints each host's result on your screen. Between runs nothing of
Ansible is running on the managed nodes. You see at once what changed and where, but the control node must
be able to reach every machine.

The catalogue is **pull**, and Ansible has a tool for it too. `ansible-pull` runs on each managed node, set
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

## Agentless: what runs where when a task runs

Ansible is called **agentless**: there is no Ansible program to install and keep running on each machine. Its
documentation lists the benefit as "low maintenance overhead by avoiding the installation of additional
software", and says it uses "SSH with existing OS credentials", OS meaning operating system. A Linux managed
node needs only what most already have: a user account that can log in over SSH to a shell, and Python,
because Ansible "requires Python to run Ansible-generated Python code" there.

Here is what happens when the task "the `nginx` package is installed" runs against a Linux server:

1. The control node renders the task's arguments for that host from its variables.
2. It connects to the server over SSH and copies the module's code across.
3. The server's Python runs the module. The module looks first (is the package installed?) and acts only if
   the answer is no. That check is what makes the task idempotent.
4. The module reports back whether it changed anything, and the control node prints `ok` or `changed`.

The playbook runs this way task by task: "after a task has executed on all target machines, Ansible moves to
the next task". So all servers finish task 1 before any starts task 2.

Routers are different. The documentation says it plainly: "Because the majority of network devices can not
run Python," and therefore "the Ansible network modules are executed on the Ansible control node". The module
runs on the controller and talks to the device through a **connection plug-in**:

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

**Versions.** Every collection has a version that "must be compatible with semantic versioning": three
numbers, major.minor.patch, where a new major number may break what worked before. A collection lists the
other collections it depends on, with version ranges, and `ansible-galaxy collection install` accepts a range
too (`>=`, `<`, `==`), installing "the most recent version that meets the range". It can install from a file
as well as from Ansible Galaxy, the public hub: that is how the image got its collections without a lab ever
reaching the internet.

Where does Ansible find them? It searches the directories in `collections_path`, by default
`~/.ansible/collections` and then `/usr/share/ansible/collections`, and also Python's own package
directories. So one collection can be installed twice, at two versions, in two places.
`ansible-galaxy collection list` shows every collection it finds, with the path and version of each, and the
documentation's own example lists one collection twice. When a module behaves differently from its
documentation, that list is the first thing to read; `ans-play-collections` teaches it.

```show
title: Two copies of one collection
text: "A controller's image has community.general at the version the team pinned. Then someone installs it again in their home directory."
simplifies: One collection and two search-path directories; the versions are called pinned and other, not real numbers.
stage:
  nodes:
    pb: {at: [60, 140], icon: "📋", label: playbook}
    home: {at: [400, 40], icon: "📁", label: "~/.ansible/collections"}
    sys: {at: [400, 240], icon: "📁", label: "/usr/share/ansible/…"}
    list: {at: [740, 140], icon: "🔍", label: collection list}
  links: [pb-home, pb-sys, home-list, sys-list]
tables:
  "ansible-galaxy collection list":
    columns: [path, collection, version]
    rows:
      - ["/usr/share/ansible/collections", community.general, pinned]
simulate:
  - caption: The image put community.general in the system directory, at the version the team pinned and tested. The list shows one copy.
    send: [{from: sys, to: list, label: "community.general", color: "#2b8a3e"}]
  - caption: "A user runs ansible-galaxy collection install community.general without a version. It lands in the first directory of the search path, the home directory."
    send: [{from: pb, to: home, label: "install (no version)", color: "#e8590c"}]
    tables: {"ansible-galaxy collection list": {set: [["~/.ansible/collections", community.general, other]]}}
  - caption: "The list now shows two copies, each with its own path and version. A playbook run by that user can pick up the copy the team never tested."
    send: [{from: home, to: list, label: "community.general", color: "#c92a2a"}, {from: sys, to: list, label: "community.general", color: "#2b8a3e"}]
    ports: {list:home: {text: other version, tone: warn}}
  - caption: "Reading the list told you both what is installed and where. Pinning the version in a requirements file, and installing only from it, keeps every controller on the same copy."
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

## Secrets: Ansible Vault and no_log

The playbooks live in Git, and `gitops-primer` explains why that is a problem for secrets: everyone who clones
the repository gets every version of every file, forever. A router password in plain text in `group_vars` is
leaked the moment it is pushed.

**Ansible Vault** "encrypts variables and files so you can protect sensitive content such as passwords or
keys". It works on two sizes of content. An **encrypted variable** is one value inside an otherwise readable
file, made with `ansible-vault encrypt_string`; it is decrypted only when a task needs it. An **encrypted
file** is a whole file, such as `group_vars/routers/vault`, decrypted whenever it is loaded. An encrypted
value looks like this (an example; the hexadecimal lines are cut short):

```text
router_password: !vault |
  $ANSIBLE_VAULT;1.2;AES256;prod
  6238373734386137346165663139...
```

The `!vault` tag marks it; the header names the format, the cipher, and here a **vault ID** label, `prod`,
which says which password opens it. You give the passwords when you run the playbook, typed at a prompt or
read from a file kept outside the repository (`--vault-id prod@<file>`). Labels are only hints: the password
with the matching label is tried first, then the others in the order given. The documentation's tip for
keeping things findable: put every variable in a readable `vars` file, point the secret ones at
`vault_`-prefixed names (`router_password: "{{ vault_router_password }}"`), and encrypt only the `vault` file.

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
text: Follow one secret from Git to a task, with and without no_log.
simplifies: One secret and one task; the vault password file and the verbose output are simplified, and the encrypted text is not shown.
stage:
  nodes:
    repo: {at: [60, 140], icon: "🗄", label: Git repository}
    ctl: {at: [360, 140], icon: "⚙", label: controller}
    srl1: {at: [660, 50], kind: router, label: srl1}
    out: {at: [660, 240], icon: "🖥", label: the run's output}
  links: [repo-ctl, ctl-srl1, ctl-out]
tables:
  "who can read the password":
    columns: [place, readable]
    rows: []
simulate:
  - caption: The repository holds group_vars/routers/vault, encrypted. Anyone with a clone sees only the vault header and hexadecimal text.
    send: [{from: repo, to: ctl, label: "encrypted vault file", color: "#1c7ed6"}]
    tables: {"who can read the password": {set: [["the repository", "no: encrypted"]]}}
  - caption: "ansible-playbook runs with --vault-id prod@ followed by a password file that is not in the repository. The controller decrypts the file for this run."
    ports: {ctl:repo: {text: decrypted in run, tone: warn}}
    tables: {"who can read the password": {set: [["the controller, during the run", "yes"]]}}
  - caption: The run uses -v. The task logs in to srl1 with the password, and without no_log the verbose output shows the task's arguments, password included.
    send: [{from: ctl, to: srl1, label: "login", color: "#e8590c"}, {from: ctl, to: out, label: "args incl. password", color: "#c92a2a"}]
    tables: {"who can read the password": {set: [["the run's output", "yes: leaked"]]}}
  - caption: "With no_log: true on the task, the same run reports the task without its details. The secret stays encrypted at rest and out of the output."
    send: [{from: ctl, to: out, label: "output hidden", color: "#2b8a3e"}]
    ports: {ctl:repo: null}
    tables: {"who can read the password": {set: [["the run's output", "no: hidden by no_log"]]}}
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

## Testing a playbook before it touches production

A playbook is code, so it can be tested like code, in layers that each catch a different mistake. The idea is
to fail early and cheaply, before the change reaches a machine that matters.

1. **Syntax.** `ansible-playbook --syntax-check` reads the playbook without running it.
2. **Lint.** ansible-lint is "a command-line tool for linting playbooks, roles and collections"; it aims to
   "promote proven practices, patterns and behaviors". Its rules come in profiles that build on each other,
   from `min` ("Ansible can load content") through `basic`, `moderate`, `safety` and `shared` to
   `production`. The `basic` profile already runs `yaml` (style, through yamllint) and `name`; `safety` adds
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
`ans-play-testing` builds this, and tests a role on a throwaway node first.

```show
title: Four layers, four kinds of mistake
text: Four changes go through the same layers. Watch which layer stops each one.
simplifies: One change per step and one host; the lint rule and the assert are one line each, and the real messages are not shown.
stage:
  nodes:
    dev: {at: [40, 140], icon: "👤", label: engineer}
    lint: {at: [230, 140], icon: "🔎", label: lint}
    chk: {at: [420, 140], icon: "👁", label: check --diff}
    web1: {at: [610, 140], kind: server, label: web1}
    ast: {at: [800, 140], icon: "✔", label: assert}
  links: [dev-lint, lint-chk, chk-web1, web1-ast]
tables:
  "stopped by":
    columns: [change, stopped by]
    rows: []
simulate:
  - caption: A task calls a module by its short name. Lint's fqcn rule stops it before anything runs.
    send: [{from: dev, to: lint, label: "short module name", color: "#c92a2a", drop: "fqcn"}]
    tables: {"stopped by": {set: [["short name", "ansible-lint"]]}}
  - caption: A template edit would rewrite the whole configuration file. The diff in check mode shows every line it would change, and the engineer stops.
    send: [{path: [dev, lint, chk], label: "template edit", color: "#e8590c", drop: "diff too big"}]
    tables: {"stopped by": {set: [["big template edit", "check --diff"]]}}
  - caption: "A port change passes lint and check mode and is applied. The service restarts, but it listens on the old port, because another file overrides it."
    send: [{path: [dev, lint, chk, web1], label: "web_port change", color: "#e8590c"}]
  - caption: "The assert that the service answers on the new port fails, and the play stops with its fail_msg. Only a test of the result could catch this one."
    send: [{from: web1, to: ast, label: "answers on 8081?", color: "#c92a2a", drop: "assert failed"}]
    tables: {"stopped by": {set: [["port change", "assert after apply"]]}}
  - caption: "Each layer caught what it could see: lint the code, check mode the intended change, assert the result. A good pipeline runs all of them."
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

## Where auto-iac stopped and this module starts

| Topic | `auto-iac` taught | This module adds |
|---|---|---|
| Targets | three FRR routers, as Linux hosts over SSH | Linux servers: users, packages, a systemd service, a configuration file with a handler (`ans-play-linux-hosts`); vendor collections on FRR and SR Linux (`ans-play-network`) |
| Modules | ansible-core's built-in modules only | collections, FQCNs, pinned versions, reading what is installed (`ans-play-collections`) |
| Variables | `group_vars`, `host_vars`, role defaults | the whole precedence order and how to find the winner (`ans-reading-precedence`) |
| Secrets | a pointer to `ansible-vault` in a Security lens | Vault files and variables, vault IDs, `no_log` (`ans-play-vault`) |
| Testing | check mode, diff mode, drift, FRR's own parser in a pipeline | ansible-lint, assert as a post-check, a role tested on a throwaway node (`ans-play-testing`) |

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
- `ans-play-testing`: ansible-lint, check mode with diff, assert tasks, a role on a throwaway node.
- `ans-play-network`: the same change on FRR and SR Linux through vendor collections.
- `ans-troubleshooting`: tickets with hidden faults in playbooks, variables and collections.
- `auto-iac-inventory`, `auto-iac-templates`, `auto-iac-idempotence`, `auto-iac-roles`: Ansible on FRR routers
  in the Networking course.

## Reference

- [Ansible concepts](https://docs.ansible.com/ansible/latest/getting_started/basic_concepts.html): control node, managed nodes, inventory, playbooks, plays, tasks, handlers, modules ("copies to and executes on each managed node (when needed)"), plugins, collections (Concepts).
- [Introduction to Ansible](https://docs.ansible.com/ansible/latest/getting_started/introduction.html): agent-less architecture, "SSH with existing OS credentials", desired state (agentless).
- [ansible-pull](https://docs.ansible.com/ansible/latest/cli/ansible-pull.html): pulls playbooks from a version-control repository and runs them on the host, via cron; "inverts the default push architecture" (push and pull).
- [Installing Ansible: control and managed node requirements](https://docs.ansible.com/ansible/latest/installation_guide/intro_installation.html): ansible-core against the ansible package; Python and an SSH user with a shell on managed nodes (agentless; collections).
- [Creating and running your first playbook / Ansible playbooks](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_intro.html): task order across hosts; modules check the desired state first; verification options `--check`, `--diff`, `--syntax-check` (agentless; testing).
- [How network automation is different](https://docs.ansible.com/ansible/latest/network/getting_started/network_differences.html): network modules run on the control node; `network_cli`, `netconf`, `httpapi` and what each speaks (agentless).
- [Using collections in a playbook](https://docs.ansible.com/ansible/latest/collections_guide/collections_using_playbooks.html): FQCNs, the `collections` keyword as a search path, roles don't inherit it, FQCN still needed for filters, lookups and tests, "we recommend you always use FQCN" (collections).
- [Installing collections](https://docs.ansible.com/ansible/latest/collections_guide/collections_installing.html): version range identifiers, "the most recent version that meets the range", installing from a tarball, `requirements.yml`, the default install path (collections).
- [Listing collections](https://docs.ansible.com/ansible/latest/collections_guide/collections_listing.html): every collection on the search paths with its path and version; the example with one collection in two paths (collections).
- [Collection galaxy.yml format](https://docs.ansible.com/ansible/latest/dev_guide/collections_galaxy_meta.html): `version` "must be compatible with semantic versioning", `dependencies` with version ranges (collections).
- [Ansible configuration settings](https://docs.ansible.com/ansible/latest/reference_appendices/config.html): `COLLECTIONS_PATHS` and its default, `COLLECTIONS_SCAN_SYS_PATH`, `DEFAULT_VAULT_PASSWORD_FILE` (collections; secrets).
- [Using variables: variable precedence](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_variables.html#understanding-variable-precedence): the 22 levels, extra vars "always win", child groups over parents, host over group (variables).
- [How to build your inventory: how variables are merged](https://docs.ansible.com/ansible/latest/inventory_guide/intro_inventory.html): "merges and flattens variables to the specific host" (variables).
- [Protecting sensitive data with Ansible Vault](https://docs.ansible.com/ansible/latest/vault_guide/vault.html): what Vault encrypts; "ONLY protects 'data at rest'"; authors' responsibility once decrypted (secrets).
- [Encrypting content with Ansible Vault](https://docs.ansible.com/ansible/latest/vault_guide/vault_encrypting_content.html): encrypted variables against encrypted files, `encrypt_string`, the `!vault` tag, the `$ANSIBLE_VAULT;1.1;AES256` and `1.2` headers with a vault ID label (secrets).
- [Using encrypted variables and files](https://docs.ansible.com/ansible/latest/vault_guide/vault_using_encrypted_content.html): `--vault-id label@source`, labels as hints, the matching label tried first, files written decrypted on the target by `copy` and `template` (secrets).
- [General tips: keep vaulted variables safely visible](https://docs.ansible.com/ansible/latest/tips_tricks/ansible_tips_tricks.html): the `vars` and `vault` files and the `vault_` prefix; testing in staging (secrets; testing).
- [Logging Ansible output](https://docs.ansible.com/ansible/latest/reference_appendices/logging.html) and [Frequently asked questions: how do I keep secret data in my playbook?](https://docs.ansible.com/ansible/latest/reference_appendices/faq.html): `no_log: true`, on a task or a play, and what it doesn't cover (`ANSIBLE_DEBUG`, debugging output) (secrets).
- [Validating tasks: check mode and diff mode](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_checkmode.html): "just a simulation", modules without check-mode support "report nothing and do nothing", tasks that depend on registered variables (testing).
- [ansible.builtin.assert](https://docs.ansible.com/ansible/latest/collections/ansible/builtin/assert_module.html): `that`, `fail_msg`, `success_msg` (testing).
- [Testing strategies](https://docs.ansible.com/ansible/latest/reference_appendices/test_strategies.html): "a fail-fast system", the assert module, check mode as a test layer, the same playbook with embedded tests in development, staging and production (testing).
- [Ansible Lint documentation](https://docs.ansible.com/projects/lint/), [profiles](https://docs.ansible.com/projects/lint/profiles/) and [the fqcn rule](https://docs.ansible.com/projects/lint/rules/fqcn/): what ansible-lint checks, the six profiles and which rules each adds, why FQCNs (collections; testing).
- [Nokia SR Linux Ansible collection](https://learn.srlinux.dev/ansible/collection/): `nokia.srlinux` uses `ansible.netcommon.httpapi` and SR Linux's JSON-RPC interface; its modules `get`, `config`, `validate`, `cli` (agentless).
- [frr.frr collection](https://github.com/ansible-collections/frr.frr): an Ansible collection for FRR with `network_cli` connections and a cliconf plug-in (agentless).
