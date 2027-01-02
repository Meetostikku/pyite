# Troubleshooting Ansible: variables, runs that report ok, and collection versions

<!-- leak-ok: ansible-playbook -->

## Introduction

**Where we are.** `ans-primer` tells Ansible's story, `ans-reading-precedence` explains where a variable's
value comes from, and the series from `ans-play-linux-hosts` to `ans-play-network` built and tested an Ansible
project for two web servers and two routers.

**What this lab practices.** Troubleshooting Ansible means working out why what a run reported and what a user
sees don't agree. The Concepts section below turns that into three questions, about values, about what a
server really runs, and about which code a run used, and into a method that reads before it changes anything.
The three tickets then give you practice with it.

**Where this lab fits.** This is the last lesson of the module `auto-ansible`, after `ans-play-network`. It
uses the method for finding a variable's value from `ans-reading-precedence`, and the habit from
`ans-play-testing` of checking what a server really does, not what a task reported.

## Before you start

- `ans-play-linux-hosts`: a web play with templates, a service and a handler (a task that runs only when another task reports a change), and reading the play recap (the counts per host at the end of a run).
- `ans-play-collections`: collections, the requirements file, and installing the team's own collection.
- `ans-reading-precedence`: the order in which Ansible picks a variable's value when several places set it.
- `ans-play-testing`: testing what a server really does, not what a task reported.

The lab also assumes you can read a service's status and a short configuration file at a Linux shell.

## Scenario

The web team manages two Debian web servers from `ctl` with the Ansible project in `/root/ans`. Yesterday it moved the site to port 8081, gave it a new title and rebuilt the project's folder on `ctl`. This morning three tickets are waiting:

| Ticket | From | What they wrote |
|---|---|---|
| 1 | the web team | "We changed the site's title to *Team web* and ran `site.yml`. srv1 shows the new title, srv2 still shows the old one. The run was green on both." |
| 2 | monitoring | "Since the port change, srv1 doesn't answer on 8081. srv2 does. We ran `site.yml` again and it says `changed=0` for srv1, so Ansible thinks all is well." |
| 3 | operations | "`motd.yml` fails on both servers since the project folder was rebuilt. The requirements file wasn't touched." |

Each ticket has one cause, in the project or on a server. The users describe what they saw; the cause may be somewhere else.

| Node | Platform | Role | Management address |
|---|---|---|---|
| `ctl` | Debian 13, ansible-core 2.19 | the Ansible control node, with the project in `/root/ans` | `eth1` `192.168.0.10/24` |
| `sw1` | Linux bridge | the management switch | (none: a switch) |
| `srv1` | Debian 13, nginx | web server | `eth1` `192.168.0.21/24` |
| `srv2` | Debian 13, nginx | web server | `eth1` `192.168.0.22/24` |

All three hosts are on the management local area network (LAN) through `sw1`. `ctl` logs in to the servers over Secure Shell (SSH) as `ansible`; the password is in `group_vars/servers/vault.yml`, encrypted with Ansible Vault, and `ansible.cfg` points at the vault password, so runs don't ask for it. The project has two playbooks: `site.yml` (the web site) and `motd.yml` (the login message, from the team's collection `lab.ops`). The **Tests** panel runs each, and *The page on port 8081, from ctl* fetches both servers' pages.

> **What's real here.** Every node is a container on the lab's virtual machine. ansible-core 2.19.11 and the collections are the versions in `ctl`'s image, nginx is Debian 13's, and every run, recap and error you see is genuine. The team's history (yesterday's change, the load test in October) is the story the lab starts from.

## Concepts for this lab

### A method for "Ansible says it worked"

An Ansible ticket usually comes down to one of three questions:

- **Which value** did a host really get, and from where?
- **What does the server really run**, as opposed to what the run reported?
- **Which code** did the run use: which module, role or collection, at which version?

Work each ticket the same way:

```mermaid
flowchart TD
  A["Reproduce it the user's way: same folder, same playbook"] --> B["Read the recap, and the first error or warning"]
  B --> C["Ask Ansible what it thinks: variables, inventory, collections"]
  C --> D["Ask the server what it does: the service, the port, the page"]
  D --> E["Change one thing, run the user's playbook, check the server again"]
  E -->|still wrong| C
```

Why is "Ansible says it worked" a ticket at all? Because of what a run claims. Ansible's introduction describes the model: "You declare the desired state of a local or remote system in your playbook," and "Ansible ensures that the system remains in that state" ([Introduction to Ansible](https://docs.ansible.com/ansible/latest/getting_started/introduction.html)). A green run is a statement about the state the playbook declares, measured by the modules it ran. What users see depends on more than that, so the method checks both sides: what Ansible thinks, and what the server does.

Every command in the first three steps reads; none changes anything. Change something only once you can say why the symptom happens.

### Asking Ansible what it thinks

| Question | Command, run in `/root/ans` |
|---|---|
| every variable a host gets from the inventory, after merging | `ansible-inventory --host srv2` |
| the whole inventory, as groups and hosts | `ansible-inventory --graph` |
| the value a host gets in an ad-hoc run: the inventory's, plus any `-e` | `ansible srv2 -m ansible.builtin.debug -a var=site_title` |
| which collections, which version, from which folder | `ansible-galaxy collection list` |
| a module's or role's documentation, from the installed copy | `ansible-doc <fqcn>` |
| every step of a run | `ansible-playbook <playbook> -vvv` |

`ansible-inventory --host` shows only what the inventory gives a host: its `group_vars`, `host_vars` and inventory variables. The ad-hoc `debug` above also sees anything given with `-e`; a `debug` task inside a play sees, on top of that, the play's and its roles' variables.

When `--host` and a `debug` task agree, the value came from the inventory. `ans-reading-precedence` gives the whole order; the part that matters most here is that a value for one host beats a value for its group, and `-e` beats everything (Ansible docs, "Understanding variable precedence").

### What `ok` means

A task reports `ok` when its module found the server already in the state the task describes, and `changed` when it had to change something. So `ok` is a statement about what the module looked at, nothing more. `ansible.builtin.template` looks at a file: is its content the one the template renders? A service task with `state: started` looks at whether the service runs. Neither asks what the running service has loaded.

Handlers run only for tasks that report `changed` in the same run (Ansible docs, "Handlers"). The play recap is a report of what the modules found, not a test of what the users see. `ans-play-testing` tested the user's view, with `uri` and `assert`.

### Asking the server what it does

| Question | Command on the server |
|---|---|
| is the service running, since when? | `systemctl status nginx` |
| which ports is something listening on, and which process? | `ss -ltnp` |
| what is in the configuration file now? | `cat /etc/nginx/conf.d/site.conf` |
| what does a user get? | `curl -s http://localhost:8081/` |

`ss -ltnp` lists listening (`-l`) TCP (Transmission Control Protocol, `-t`) sockets, with numeric ports (`-n`) and the process that owns each (`-p`).

### Which copy of a collection

A collection can be in more than one folder of `collections_path`, at different versions. `ansible-galaxy collection list <name>` lists every copy it finds and the folder each is in. When a role fails, its error names the path of the role it ran, and that path says which copy it was. A role with `meta/argument_specs.yml` checks the variables it gets before its first task (Ansible docs, "Role argument validation"), so an option the role doesn't know stops the play with a validation error.

## Part 1 — Ticket 1: srv2 keeps the old title

### Where to look

Reproduce it first: run the playbook and fetch both pages, the way the web team did.

```bash on:ctl
cd /root/ans
ansible-playbook site.yml
curl -s http://srv1:8081/; curl -s http://srv2:8081/
```

The run is green, and srv2 answers with the old title. srv1 doesn't answer on 8081 at all: that is ticket 2's symptom, so leave it for Part 2. Both servers run the same play with the same template, so the template can't be different. What could be different is the **value** each host gets for `site_title`. Ask Ansible, before looking at any file:

```bash on:ctl
cd /root/ans
ansible servers -m ansible.builtin.debug -a var=site_title
ansible-inventory --host srv1
ansible-inventory --host srv2
```

| Command | What it does |
|---|---|
| `ansible servers -m ansible.builtin.debug -a var=site_title` | prints the value each server really uses for `site_title` |
| `ansible-inventory --host srv1` | prints every inventory variable `srv1` gets, as JSON (JavaScript Object Notation) |

Then find where each value is written: `grep -rn site_title group_vars host_vars` lists every file under the two inventory folders that sets it.

```show
title: "Where one variable can come from"
text: "Step through how Ansible picks one value for a variable that several files set, for one host."
simplifies: "Only the inventory's own layers and extra vars are drawn; ans-reading-precedence has the full order of about twenty sources."
stage:
  nodes:
    all: {at: [40, 40], icon: "📄", label: "group_vars/all"}
    grp: {at: [40, 130], icon: "📄", label: "group_vars/<group>"}
    host: {at: [40, 220], icon: "📄", label: "host_vars/<host>"}
    core: {at: [300, 130], icon: "🧠", label: "the host's variables"}
    extra: {at: [560, 130], icon: "⌨", label: "-e on the command line"}
  links:
    - all-core
    - grp-core
    - host-core
    - extra-core
tables:
  "one variable, one host":
    columns: [source, "set here?", "wins over"]
    rows:
      - [group_vars/all, "?", "nothing below it"]
      - ["group_vars/<group>", "?", "all"]
      - ["host_vars/<host>", "?", "every group"]
      - ["-e", "?", "everything"]
simulate:
  - caption: "Ansible collects the variable from every place that sets it for this host. A file that doesn't set it adds nothing."
    send: [{from: all, to: core, label: "maybe", color: "#1c7ed6"}, {from: grp, to: core, label: "maybe", color: "#1c7ed6", at: 0.3}, {from: host, to: core, label: "maybe", color: "#1c7ed6", at: 0.6}]
  - caption: "A value for the host itself beats a value for any of its groups, and a group beats the all group. A more specific place wins."
  - caption: "-e on the command line beats every file. Use it to test an idea for one run, not as a fix."
    send: [{from: extra, to: core, label: "-e site_title=…", color: "#e8590c"}]
  - caption: "So the first question for a host that behaves differently: which places set the variable for that host, and which of them is the most specific?"
```

**Predict.** If `debug` and `ansible-inventory --host` both show the old title for one server only, how many files can that value come from, and what kind of file is the likeliest?

**Task 1.** Make srv2 serve the site's current title, *Team web*, like srv1, without changing what srv1 gets. Test it with **Run site.yml** and *The page on port 8081, from ctl*.

**What the check confirms.** It fetches srv2's page on port 8081 and passes when it contains `<h1>Team web</h1>`.

## Part 2 — Ticket 2: green run, no site on srv1

### Where to look

The ticket says the run reports `changed=0` for srv1 and the server doesn't answer. Both can be true at once: the run reports what the modules found, the user sees what nginx does. Reproduce, then put the two side by side.

```bash on:ctl
cd /root/ans
ansible-playbook site.yml
curl -s -m 3 http://srv1:8081/ || echo "nothing on srv1:8081"
```

Then ask srv1 itself:

```on:srv1
cat /etc/nginx/conf.d/site.conf
systemctl status nginx --no-pager
ss -ltnp
```

| Command | What it does |
|---|---|
| `cat /etc/nginx/conf.d/site.conf` | the configuration file as it is on disk now, which is what the template task compares with |
| `systemctl status nginx --no-pager` | whether nginx runs, since when, and its last log lines; `--no-pager` prints and returns instead of opening a pager |
| `ss -ltnp` | every listening TCP port, and the process that owns it |

Compare the file with the listening ports. Then ask: which of the playbook's tasks, if any, would make nginx act on the file, and when does that task run?

```show
title: "What a green run looks at"
text: "Step through site.yml's last tasks on one server, and what each one compares."
simplifies: "Only the configuration task, the service task and the handler are drawn; the other tasks compare files the same way."
tables:
  "what is compared":
    columns: [task, "looks at", "reports"]
    rows: []
simulate:
  - caption: "The configuration task renders site.conf.j2 and compares it with the file on the server's disk."
    send: [{path: [ctl, sw1, srv1], label: "template: compare file", color: "#e8590c"}]
    tables: {"what is compared": {set: [["The nginx configuration", "the file on disk", "ok if the same"]]}}
  - caption: "The service task asks systemd whether nginx runs and is enabled."
    send: [{path: [ctl, sw1, srv1], label: "systemd: running?", color: "#e8590c"}]
    tables: {"what is compared": {set: [["Keep nginx running", "running and enabled", "ok if both"]]}}
  - caption: "The handler runs only if a task in this run reported changed and notified it."
    tables: {"what is compared": {set: [["Reload nginx (handler)", "nothing: it only runs when notified", "runs or not"]]}}
  - caption: "No task asks nginx which configuration it has loaded, or which port it listens on. That question has to be asked on the server, or with a test like ans-play-testing's."
```

**Predict.** If the file on disk already says 8081 and nginx listens on something else, what would a third run of `site.yml` report, and why?

**Task 2.** Make srv1 answer on port 8081 with the site, and leave the project so that the next real change of the configuration still reaches nginx. Test it with *The page on port 8081, from ctl*.

**What the check confirms.** It fetches srv1's page on port 8081 and passes when it contains `Served by srv1`.

## Part 3 — Ticket 3: motd.yml fails since the rebuild

### Where to look

Reproduce it, and read the first error to the end: it says which role failed, why, and where that role was found.

```bash on:ctl
cd /root/ans
ansible-playbook motd.yml
```

Then compare what the project asks for with what Ansible can see:

```bash on:ctl
cd /root/ans
cat collections/requirements.yml
ansible-galaxy collection list lab.ops
ls /srv/collections/
```

| Command | What it does |
|---|---|
| `cat collections/requirements.yml` | the collections, and versions, the project was tested with |
| `ansible-galaxy collection list lab.ops` | every copy of `lab.ops` in `collections_path`, with its folder and version |
| `ls /srv/collections/` | the release tarballs the team publishes on `ctl` |

`ansible-doc -t role lab.ops.motd` shows the options the installed role accepts, from its argument specs.

```show
title: "From a role's name to the code that runs"
text: "Step through how a play's role lab.ops.motd becomes one copy on disk, and what that copy checks first."
simplifies: "A healthy install from ans-play-collections, not this ticket's: one copy of lab.ops, in the project. A role's defaults and handlers are left out."
scene:
  type: tree
  from: "ans-play-collections: its Part 3 install path; the files from its configs/ctl.sh"
  nodes:
    - {id: cp, label: collections_path}
    - {id: proj, parent: cp, label: /root/ans/collections}
    - {id: ac, parent: proj, label: ansible_collections/}
    - {id: ops, parent: ac, label: lab/ops/}
    - {id: role, parent: ops, label: roles/motd/}
    - {id: spec, parent: role, label: meta/argument_specs.yml}
    - {id: tasks, parent: role, label: tasks/main.yml}
    - {id: share, parent: cp, label: /usr/share/ansible/…}
simulate:
  - caption: "The play names the role lab.ops.motd: namespace lab, collection ops, role motd. Ansible searches the folders of collections_path, in the order ansible.cfg gives."
    mark: {cp: {text: searched in order, tone: info}}
  - caption: "The first folder holding ansible_collections/lab/ops wins, and later folders aren't asked. ansible-galaxy collection list lab.ops prints every copy, with its folder and version, in the same order."
    mark: {ops: {text: first copy found, tone: ok}, share: {text: not reached, tone: muted}}
  - caption: "Before the role's first task, Ansible checks the variables the play gives it against that copy's meta/argument_specs.yml. ansible-doc -t role lab.ops.motd prints the same list of options."
    mark: {spec: {text: options checked here, tone: info}}
  - caption: "Only then does tasks/main.yml run. So the copy's folder and version decide which options a play may pass; the requirements file says which version the project was tested with."
    mark: {tasks: {text: then the tasks run, tone: ok}}
```

**Predict.** The requirements file wasn't touched, but the project folder was rebuilt. What, besides the requirements file, would a rebuild have to recreate for the playbook to run the code it was tested with?

**Task 3.** Make `motd.yml` run on both servers, with the code the project's requirements file names, without changing `motd.yml` or the requirements file. Test it with **Run motd.yml**.

**What the check confirms.** It passes when `ansible-galaxy collection list lab.ops`, run in `/root/ans`, lists the project's own folder first at the version the requirements file pins, and when `/etc/motd` on both servers has the `Contact:` line.

## Implementation notes

- **`ansible-inventory --host` versus `debug`.** The first shows the inventory's merged view. An ad-hoc `debug` adds `-e`; a `debug` task in a play also sees play and role variables. When they differ, the value came from outside the inventory.
- **`ansible-doc -t role`** reads a role's argument specs from the installed copy, so it shows what *that* copy accepts.
- **No internet.** Every command here works offline; `ansible-galaxy` on this site can only install from files on `ctl`.

## Summary

- An Ansible ticket usually comes down to one of three questions: which value a host really got, what the server really runs, or which code the run used.
- You worked each ticket in the same order: reproduce it the user's way, read the recap and the first error, ask Ansible what it thinks, ask the server what it does, and only then change one thing.
- The first steps only read. Change something once you can say why the symptom happens.
- Ansible can show the variables the inventory gives a host, the value an ad-hoc run uses, and the collections it finds, with their versions and folders.
- A run reports what its modules looked at. That is a statement about the state the playbook declares, not a test of what users see.
- The server answers for itself: its service status, its listening ports, its files, and the page a user gets.
- You ended each ticket by testing the result the user had asked for, not by reading the recap alone.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Play recap | the report, per host, of what a run's modules found; not a test of what users see | What ok means |
| Ok and changed | the module found the described state already there, or had to change something | What ok means |
| Inventory view | the variables a host gets from the inventory after merging | Asking Ansible what it thinks |
| Debug | a module that prints the value a host gets for a variable | Asking Ansible what it thinks |
| Extra vars | values given on the command line for one run, which beat every other source | Asking Ansible what it thinks |
| Listening socket | a port on which a process waits for connections | Asking the server what it does |
| Collections path | the folders Ansible searches for collections | Which copy of a collection |
| Argument specs | the list a role checks its variables against before its first task | Which copy of a collection |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ans-troubleshooting
```

## Further consideration

1. Which test, run after every change, would have caught tickets 1 and 2 before users did?
2. A host-specific file can be the right answer for a host that really is different. How would you make such an exception visible to the next person who changes the group's value?
3. The project folder was rebuilt by hand. What would you put in the team's pipeline so that a rebuilt `ctl` always runs the pinned code?

## Reference

- [Ansible docs, Understanding variable precedence](https://docs.ansible.com/projects/ansible/latest/playbook_guide/playbooks_variables.html#understanding-variable-precedence): host over group, extra vars over everything (Concepts, Part 1)
- [`ansible-inventory`](https://docs.ansible.com/projects/ansible/latest/cli/ansible-inventory.html): `--host`, `--graph` (Concepts, Part 1)
- [Ansible docs, Handlers](https://docs.ansible.com/projects/ansible/latest/playbook_guide/playbooks_handlers.html#controlling-when-handlers-run): handlers run when a task reports changed (Concepts, Part 2)
- [Ansible docs, Listing collections](https://docs.ansible.com/projects/ansible/latest/collections_guide/collections_listing.html#collections-listing): every copy and its folder (Concepts, Part 3)
- [Ansible configuration, COLLECTIONS_PATHS](https://docs.ansible.com/projects/ansible/latest/reference_appendices/config.html#collections-paths): the search path (Part 3)
- [Ansible docs, Role argument validation](https://docs.ansible.com/projects/ansible/latest/playbook_guide/playbooks_reuse_roles.html#role-argument-validation): argument specs checked before a role's tasks (Concepts, Part 3)
- [Ansible docs, requirements file](https://docs.ansible.com/projects/ansible/latest/collections_guide/collections_installing.html#collection-requirements-file): what a requirements file pins (Part 3)
- [Introduction to Ansible](https://docs.ansible.com/ansible/latest/getting_started/introduction.html): "declare the desired state", "Ansible ensures that the system remains in that state" (Concepts)
