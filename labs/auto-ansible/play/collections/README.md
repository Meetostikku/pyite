# Collections: where modules come from, and which version

## Before you start

- `ans-play-linux-hosts`: `site.yml`, the servers, `become` (running a task as root) and the play recap (the counts per host at the end of a run).
- `ans-primer`: modules, collections and fully qualified names, in outline. This lab works with them.

You should also know what a Secure Shell (SSH) key pair is, in outline; Part 2 explains how this lab uses one. A **role**, which Part 3 installs, is a set of tasks packaged with its own default values so that several playbooks can use it.

## Scenario

`site.yml` works, but nobody could say what it needs to keep working. It uses modules from `ansible.builtin`; this lab adds modules from two more collections and the team's own roles. If `ctl` is rebuilt next year with newer collections, would the playbook still do the same thing? Today nobody knows which versions it was tested with.

So in this lab you write those versions down in a **requirements file**, use modules from other collections by their full names, and install the team's own collection, `lab.ops`, at the version the playbook needs. On the way, `ctl` stops logging in to the servers' Secure Shell (SSH) with a password.

| Node | Platform | Role | Management address |
|---|---|---|---|
| `ctl` | Debian 13, ansible-core 2.19 | the Ansible control node; holds the collections and the team's release tarballs | `eth1` `192.168.0.10/24` |
| `srv1` | Debian 13 | web server, managed by Ansible | `eth1` `192.168.0.21/24` |
| `srv2` | Debian 13 | web server, managed by Ansible | `eth1` `192.168.0.22/24` |
| `r1` | FRR 10.4, AS65001 | router (`ans-play-network`) | `eth1` `192.168.0.1/24` |
| `srl1` | Nokia SR Linux 25.10, AS65002 | router (`ans-play-network`) | `e1-1` `192.168.0.2/24` |

The servers run the site from the last lab. `ctl` has an SSH key pair, `/root/.ssh/id_ed25519` and its `.pub`, that no server trusts yet. The team's collection `lab.ops` was released twice; its tarballs are in `/srv/collections/`.

## Concepts for this lab

### Collections and fully qualified names

A **collection** is a package of Ansible content: modules, roles, plugins and their documentation, released together with one version number. Collections are named `namespace.collection`: `ansible.posix` is the `posix` collection in the `ansible` namespace. A **fully qualified collection name** (FQCN) names one piece of content inside one collection (Ansible glossary, "FQCN"):

```text
ansible.posix.authorized_key
└──┬──┘ └─┬─┘ └─────┬──────┘
namespace  collection   module
```

Even the modules you have used so far are in a collection: `ansible.builtin`, which ships inside ansible-core itself. So `copy` and `ansible.builtin.copy` are the same module here, and the long name says where it comes from, without any doubt. A short name is looked up through a search list, and what it finds depends on which collections the play names and has installed. The FQCN doesn't depend on any of that, and `ans-play-testing`'s linter asks for it.

Since Ansible 2.10 the engine and the collections are separate, so that each can be released on its own
timeline (the Background section tells how that came about). For a team the result is this lab's subject: each collection has its own version, so which version runs
is now a choice someone has to make and write down.

### Where collections live, and who installs them

`ansible.cfg` says where Ansible looks for collections:

```text
collections_path = ./collections:/usr/share/ansible/collections
```

Two folders, separated by colons: the project's own `collections/`, and `/usr/share/ansible/collections`, where `ctl`'s image put the collections it ships. Inside each, a collection sits in `ansible_collections/<namespace>/<collection>/`. `ansible-galaxy collection list` lists each folder and what it holds (Ansible docs, "Listing collections").

`ansible-galaxy collection install` installs collections. Without other arguments it fetches them from Ansible Galaxy, the public collection server on the Internet. This site has no Internet, so every install here uses `--offline`: install only from what is on `ctl` already, a tarball or a local folder, and never contact a server (ansible-core 2.14 and later). `-p ./collections` says which folder to install into.

### A requirements file

A requirements file lists the collections a project needs, one entry each (Ansible docs, "Install multiple collections with a requirements file"):

| Key | Means |
|---|---|
| `name` | the collection's name, or for a tarball its path |
| `version` | an exact version (`"2.2.2"`), or a range such as `">=2.0.0,<3.0.0"` |
| `type` | where it comes from: `galaxy` (the default, a Galaxy server), `file` (a tarball), `dir`, `git`, `url` |

An exact version per collection is a **pin**. With pins, `ctl` today and a new `ctl` next year install the same code, and an upgrade becomes a change someone makes on purpose and tests.

A range is the looser choice, and it only works because a collection's version "must be compatible with
semantic versioning" (Ansible docs, "Collection galaxy.yml format"). That specification was written against
what it calls "dependency hell": versions pinned so tightly that nothing can be upgraded, or accepted so
loosely that anything might arrive.

Its answer is a meaning for each of a version's three numbers ([Semantic Versioning 2.0.0](https://semver.org/)):

- the **major** number changes "when you make incompatible API changes", Application Programming Interface
  (API) meaning the way other code uses yours;
- the **minor** number adds backward-compatible features;
- the **patch** number makes backward-compatible bug fixes.

So "at least 2.0.0, below 3.0.0" says "fixes and
features, but nothing that may break us". A pin says "exactly what we tested", and trusts no promise at all.

## Part 1 — What ctl has, written down

### The idea

Before pinning anything, find out what is there. Two commands answer it:

```bash on:ctl
cd /root/ans
ansible --version
ansible-galaxy collection list
```

`ansible --version` shows the ansible-core version and the search path, `ansible collection location = /root/ans/collections:/usr/share/ansible/collections`. The list, trimmed:

```text
# /usr/lib/python3/dist-packages/ansible/_internal/ansible_collections
Collection                               Version
---------------------------------------- -------
ansible._protomatter                     2.19.11

# /usr/share/ansible/collections/ansible_collections
Collection                               Version
---------------------------------------- -------
ansible.netcommon                        8.8.1
ansible.posix                            2.2.2
ansible.utils                            6.1.1
community.general                        14.1.0
community.library_inventory_filtering_v1 1.1.5
frr.frr                                  2.0.2
netbox.netbox                            3.24.0
nokia.srlinux                            1.1.1
```

The first folder is ansible-core's own, internal content; `ansible.builtin` is part of ansible-core and isn't listed. The second is the image's set. The project's `collections/` folder doesn't exist yet, so it isn't listed. `ansible-doc -l ansible.posix` lists one collection's modules, and `ansible-doc ansible.posix.authorized_key` shows one module's documentation, offline, from the installed copy.

```show
title: "How Ansible finds ansible.posix.authorized_key"
text: "Step through what Ansible does with one fully qualified name in a task, with the folders ctl really has."
simplifies: "Ansible builds this lookup once when it starts and caches it; plugin routing (renamed and redirected modules) is left out. ansible --version and the collection list are trimmed to the lines that matter."
scene:
  - {type: terminal, host: "root@ctl: /root/ans", prompt: "#", from: "ans-play-collections, ansible-core 2.19.11 on ctl (Part 1)"}
  - type: tree
    from: "ans-play-collections: collections_path in ansible.cfg, and the collection list (Part 1)"
    nodes:
      - {id: cp, label: collections_path}
      - {id: proj, parent: cp, label: ./collections}
      - {id: share, parent: cp, label: /usr/share/ansible}
      - {id: col, parent: share, label: collections/}
      - {id: ac, parent: col, label: ansible_collections/}
      - {id: ns, parent: ac, label: ansible/}
      - {id: posix, parent: ns, label: posix/}
      - {id: mods, parent: posix, label: plugins/modules/, hidden: true}
      - {id: mod, parent: mods, label: authorized_key.py, hidden: true}
simulate:
  - caption: "The task names ansible.posix.authorized_key: namespace ansible, collection posix, module authorized_key. Ansible looks for it in the folders of collections_path, in the order given."
    run:
      cmd: ansible --version
      out: "ansible collection location = /root/ans/collections:/usr/share/ansible/collections"
      hl: {"/root/ans/collections": info, "/usr/share/ansible/collections": info}
    mark: {cp: {text: "two folders, in order", tone: info}}
  - caption: "First the project's own folder. It doesn't exist yet, so it holds nothing."
    mark: {proj: {text: not there yet, tone: muted}}
  - caption: "Then the image's folder. The collection list shows ansible.posix there, at version 2.2.2."
    run:
      cmd: ansible-galaxy collection list
      out: |
        # /usr/share/ansible/collections/ansible_collections
        Collection                               Version
        ---------------------------------------- -------
        ansible.posix                            2.2.2
      hl: {"ansible.posix                            2.2.2": ok}
    mark: {posix: {text: "found: 2.2.2", tone: ok}}
  - caption: "The module is plugins/modules/authorized_key.py inside it. That file is packed into the AnsiballZ file and copied to the servers: the version that runs is whatever the search found first."
    add: [mods, mod]
    mark: {mod: {text: the code that runs, tone: ok}}
```

**Predict.** `--offline` forbids any contact with a Galaxy server. What will `ansible-galaxy collection install -r` do when every collection in the file is already installed at exactly the pinned version? And when one pin names a version `ctl` doesn't have?

**Task 1.** Write `collections/requirements.yml`, pinning the six collections this series uses to the versions `ctl` has, and check it offline:

```bash on:ctl
cd /root/ans
mkdir -p collections
cat > collections/requirements.yml <<'YAML'
---
# The collections this project uses, each pinned to the version it was tested with
collections:
  - name: ansible.posix
    version: "2.2.2"
  - name: community.general
    version: "14.1.0"
  - name: ansible.netcommon
    version: "8.8.1"
  - name: ansible.utils
    version: "6.1.1"
  - name: frr.frr
    version: "2.0.2"
  - name: nokia.srlinux
    version: "1.1.1"
YAML
ansible-galaxy collection install -r collections/requirements.yml --offline
```

If your `ansible-galaxy collection list` showed other versions, write those: the pins must say what `ctl` has.

| Line | What it does |
|---|---|
| `version: "2.2.2"` | an exact pin, in quotes so YAML (YAML Ain't Markup Language) keeps it as text |
| `ansible.netcommon`, `ansible.utils` | the network collections' own dependencies: `frr.frr` and `nokia.srlinux` need them, so they are pinned too |
| `-r collections/requirements.yml` | install what the file lists |
| `--offline` | use only what is on `ctl`; never contact a Galaxy server |

### What happened

```text
Starting galaxy collection install process
Nothing to do. All requested collections are already installed. If you want to reinstall them, consider using `--force`.
```

Every pin matched an installed collection, so there was nothing to install: the file describes `ctl` exactly. That is the Predict's first answer, and it is also a test. Change one pin to a version `ctl` doesn't have, say `"2.2.3"`, and run the same command: it fails, because the only place it could get that version is a Galaxy server, and `--offline` forbids that. Put the pin back afterwards. A new `ctl` that runs this command either gets the same versions or stops.

`community.library_inventory_filtering_v1` isn't in the file: it is a dependency of `community.general`, and a collection's own dependencies are installed with it.

```quiz
question: "ctl is rebuilt with community.general 15.0.0. What does install -r collections/requirements.yml --offline do?"
choices:
  - text: "It fails: 14.1.0 is pinned and isn't on ctl, and --offline can't fetch it"
    correct: true
    why: "An exact pin accepts only that version. Without a tarball of 14.1.0 on ctl, the install can't satisfy the file, and it says so instead of running with untested code."
  - text: "It accepts 15.0.0, because a newer version is compatible"
    why: "An exact pin is exact. A range like \">=14.1.0,<15.0.0\" would say what is compatible, and here would still refuse 15.0.0."
  - text: "It downloads 14.1.0 from Galaxy"
    why: "--offline forbids any contact with a Galaxy server."
```

## Part 2 — Modules from two more collections

### The idea

`ctl` still logs in with a password, written in the inventory. SSH can instead log in with a **key pair**: the private key stays on `ctl`, and the public key goes into `~/.ssh/authorized_keys` of the account on each server. The server then lets in whoever proves they hold the private key, with no password over the wire. `ansible.posix.authorized_key` adds a public key to that file and leaves any other keys in it alone (`authorized_key` module docs).

The site's admins also need one thing as root: reload nginx after editing the site. Rather than give `webadmins` all of `sudo`, give them exactly that command. A **sudoers rule** in `/etc/sudoers.d/` says who may run what as root; `community.general.sudoers` writes one rule per file:

| Option | Here | Means |
|---|---|---|
| `name` | `webadmins-nginx` | the rule's file name in `/etc/sudoers.d/` |
| `group` | `webadmins` | the rule applies to every member of the group |
| `commands` | `/usr/bin/systemctl reload nginx` | the only command allowed, with these exact arguments |
| `nopassword` | `true` | `sudo` won't ask for the user's password. This is the module's default, so writing it down makes the choice visible |

The module checks the file with `visudo` before it puts it in place (its `validation: detect` default), so a broken rule can't lock everyone out of `sudo`.

`ansible.posix` and `community.general` are different kinds of collection. `ansible.posix` is maintained by the Ansible community for POSIX (Portable Operating System Interface) systems such as Linux; `community.general` is a large collection of community-maintained modules for many products. Both are in Ansible's community package. The FQCN in each task says which one the task depends on.

```show
title: "From password to key"
text: "Step through Task 2 on srv1: the key goes in with the old password, then the password goes away."
simplifies: "SSH's key exchange and the public-key signature are drawn as one frame each; the SSH user-authentication protocol has more messages."
tables:
  "how ctl logs in to srv1":
    columns: [step, method]
    rows:
      - [now, "password from main.yml"]
simulate:
  - caption: "The play runs as before, logging in with the password. authorized_key reads ctl's public key on ctl (the lookup runs on the control node) and adds it to /home/ansible/.ssh/authorized_keys on srv1."
    send: [{path: [ctl, sw1, srv1], label: "authorized_key", color: "#e8590c"}]
  - caption: "sudoers writes /etc/sudoers.d/webadmins-nginx after visudo has checked it."
    send: [{path: [ctl, sw1, srv1], label: "sudoers", color: "#e8590c"}]
  - caption: "ansible_password leaves main.yml. The next login offers the key: srv1 finds the public key in authorized_keys and asks ctl to sign a challenge with the private key."
    send: [{path: [ctl, sw1, srv1], label: "publickey ed25519", color: "#1c7ed6"}, {path: [srv1, sw1, ctl], label: "OK, signed", color: "#2b8a3e", at: 0.9}]
    tables: {"how ctl logs in to srv1": {set: [[now, "ctl's key"], [sudo, "password, still in main.yml"]]}}
```

```show
title: "ctl's SSH sessions, live"
text: "Run the ping at the end of Task 2 while this card is live: the sessions to srv1 and srv2 now log in with ctl's key."
live:
  link: ctl:eth1
  filter: SSH
```

**Predict.** After Task 2, `group_vars/servers/main.yml` no longer has `ansible_password`. Which part of the play still needs a password, and why?

**Task 2.** Add a play that installs `ctl`'s key and the `sudo` rule, run it, then take the SSH password out of the inventory:

```bash on:ctl
cd /root/ans
cat >> site.yml <<'YAML'

- name: Access to the servers
  hosts: servers
  become: true
  tasks:
    - name: Let ctl's public key log in as ansible
      ansible.posix.authorized_key:
        user: ansible
        key: "{{ lookup('ansible.builtin.file', '/root/.ssh/id_ed25519.pub') }}"

    - name: Web admins may reload nginx, and nothing else, without a password
      community.general.sudoers:
        name: webadmins-nginx
        group: webadmins
        commands: /usr/bin/systemctl reload nginx
        nopassword: true
YAML
ansible-playbook site.yml
cat > group_vars/servers/main.yml <<'YAML'
---
# How ctl logs in to the servers: with ctl's SSH key (ans-play-collections). sudo still asks for the account's
# password; a test password for this lab series only, which ans-play-vault takes out of plain text.
ansible_user: ansible
ansible_become_password: srv-lab-pw
YAML
ansible servers -m ansible.builtin.ping
```

| Line | What it does |
|---|---|
| `- name: Access to the servers` | a second play in the same file, at the left margin; plays run in order |
| `lookup('ansible.builtin.file', …)` | a **lookup plugin**: it runs on `ctl` and returns the file's text, here the public key |
| `user: ansible` | whose `authorized_keys` gets the key, on the server |
| `cat > group_vars/servers/main.yml` | rewrites the file without `ansible_password` |

### What happened

The second play reports `changed: [srv1]` and `changed: [srv2]` for both tasks; the first play's tasks are all `ok`. Then the ping answers `pong` from both servers without a password. On `srv1`:

```on:srv1
cat /etc/sudoers.d/webadmins-nginx
sudo -l -U webadmin
```

```text
%webadmins ALL=NOPASSWD: /usr/bin/systemctl reload nginx
...
User webadmin may run the following commands on srv1:
    (root) NOPASSWD: /usr/bin/systemctl reload nginx
```

`%webadmins` is `sudoers` syntax for a group. The Predict's answer is `become`: `sudo` on the servers still asks the `ansible` account for its password, so `ansible_become_password` stays. The key replaced only the SSH login.

```quiz
question: "The Access play's first task says ansible.posix.authorized_key. Which collection must a new ctl have for that task to run?"
choices:
  - text: "ansible.posix, at a version that has the authorized_key module"
    correct: true
    why: "The FQCN names the collection, so the dependency is written in the task itself, and the requirements file pins it."
  - text: "None: authorized_key ships with ansible-core"
    why: "ansible-core ships only ansible.builtin. authorized_key moved to ansible.posix, outside ansible-core."
  - text: "community.general, which holds every module that isn't built in"
    why: "community.general is one collection among many; the name before the module says which one this task needs."
```

## Part 3 — The team's own collection, at a pinned version

### The idea

Teams package what they share as a collection too. `lab.ops` is the operations team's: one role, `motd`, writes `/etc/motd`, the message a user sees after logging in. It was released twice:

| Release | What changed |
|---|---|
| 1.0.0 | the role takes `motd_text` |
| 1.1.0 | adds `motd_contact`, who to call about the server, written as a `Contact:` line |

A release is a tarball, built by `ansible-galaxy collection build` from the collection's source; a requirements entry with `type: file` installs it. The role's `meta/argument_specs.yml` lists the options the role accepts and their types. Ansible checks the variables passed to a role against that list before the role's first task, and stops if they don't match (Ansible docs, "Role argument validation"). The playbook uses `motd_contact`, so it needs 1.1.0.

Install it into the project, not into `ctl`'s shared folder: then the project's `collections/` holds exactly what this project was tested with, and another project on `ctl` can use another release.

```show
title: "A release tarball into the project"
text: "Step through installing lab.ops 1.1.0 with -p ./collections, and the role running from that copy."
simplifies: "The install's skipping lines for the other pins are cut to one, and the run to the role's two tasks and srv1's recap, with its column padding removed. The tree shows the release's own files; the manifest and checksum files ansible-galaxy adds are left out."
scene:
  - {type: terminal, host: "root@ctl: /root/ans", prompt: "#", from: "ans-play-collections, ansible-core 2.19.11 on ctl (What happened, Part 3)"}
  - type: tree
    from: "ans-play-collections: install path from the run; the release's files from the lab's configs/ctl.sh"
    nodes:
      - {id: proj, label: ./collections}
      - {id: req, parent: proj, label: requirements.yml}
      - {id: ac, parent: proj, label: ansible_collections/, hidden: true}
      - {id: lab, parent: ac, label: lab/, hidden: true}
      - {id: ops, parent: lab, label: ops/, hidden: true}
      - {id: role, parent: ops, label: roles/motd/, hidden: true}
      - {id: spec, parent: role, label: meta/argument_specs.yml, hidden: true}
      - {id: tasks, parent: role, label: tasks/main.yml, hidden: true}
simulate:
  - caption: "ansible-galaxy reads the requirements file. Every collection already installed at its pin is skipped; nothing is fetched, because of --offline."
    run:
      cmd: ansible-galaxy collection install -r collections/requirements.yml -p ./collections --offline
      out: |
        'ansible.posix:2.2.2' is already installed, skipping.
        ...
      hl: {"already installed, skipping": info}
    mark: {req: {text: pins read, tone: info}}
  - caption: "The type: file entry is new: the tarball lab-ops-1.1.0.tar.gz is unpacked into the project, under ansible_collections/lab/ops."
    run:
      out: |
        Installing 'lab.ops:1.1.0' to '/root/ans/collections/ansible_collections/lab/ops'
        lab.ops:1.1.0 was installed successfully
      hl: {"lab.ops:1.1.0 was installed successfully": ok}
    add: [ac, lab, ops, role, spec, tasks]
    mark: {ops: {text: "1.1.0", tone: ok}}
  - caption: "The play names the role lab.ops.motd. Before its first task, Ansible checks the variables against this copy's argument specs, which list motd_contact."
    run:
      cmd: ansible-playbook site.yml
      out: |
        TASK [lab.ops.motd : Validating arguments against arg spec 'main' - Write /etc/motd, the message a…
        ok: [srv1]
        ok: [srv2]
      hl: {"Validating arguments against arg spec 'main'": info}
    mark: {spec: {text: checked first (ok), tone: ok}}
  - caption: "Then the role's task writes /etc/motd. It is the only change in the run: the first two plays were already right."
    run:
      out: |
        TASK [lab.ops.motd : Write /etc/motd] ******************************************
        changed: [srv1]
        changed: [srv2]

        PLAY RECAP *********************************************************************
        srv1 : ok=16 changed=1 unreachable=0 failed=0 skipped=0 rescued=0 ignored=0
      hl: {"changed=1": warn}
    mark: {tasks: {text: wrote /etc/motd, tone: warn}}
```

**Predict.** Which tasks in the full run of `site.yml` will report `changed`, now that it has three plays?

**Task 3.** Pin `lab.ops` 1.1.0 in the requirements file, install it into the project, and add a play that runs its role on both servers:

```bash on:ctl
cd /root/ans
cat >> collections/requirements.yml <<'YAML'
  - name: /srv/collections/lab-ops-1.1.0.tar.gz
    type: file
YAML
ansible-galaxy collection install -r collections/requirements.yml -p ./collections --offline
cat >> site.yml <<'YAML'

- name: Login message
  hosts: servers
  become: true
  roles:
    - role: lab.ops.motd
      motd_contact: "Lab operations, ops@lab.example"
YAML
ansible-playbook site.yml
ansible-galaxy collection list lab.ops
```

| Line | What it does |
|---|---|
| `name: /srv/collections/lab-ops-1.1.0.tar.gz` with `type: file` | a tarball on `ctl`; its version is inside it, so the file name is the pin |
| `-p ./collections` | install into the project's folder |
| `roles: - role: lab.ops.motd` | a role by its FQCN: collection `lab.ops`, role `motd` |
| `motd_contact: …` | a variable for this role only, set where the role is listed |

### What happened

```text
'ansible.posix:2.2.2' is already installed, skipping.
...
Installing 'lab.ops:1.1.0' to '/root/ans/collections/ansible_collections/lab/ops'
lab.ops:1.1.0 was installed successfully
```

Then the run. Only the new play changes anything, and its role starts with the argument check:

```text
TASK [lab.ops.motd : Validating arguments against arg spec 'main' - Write /etc/motd, the message a user sees at login] ***
ok: [srv1]
ok: [srv2]

TASK [lab.ops.motd : Write /etc/motd] ******************************************
changed: [srv1]
changed: [srv2]

PLAY RECAP *********************************************************************
srv1                       : ok=16   changed=1    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

So the Predict's answer: one task per server, the motd. The first two plays were already right. On `srv1`:

```on:srv1
cat /etc/motd
```

```text
Managed by Ansible. Changes made by hand are overwritten.
Contact: Lab operations, ops@lab.example
```

The first line is `motd_text`'s default from the role; the second exists only since 1.1.0. `ansible-galaxy collection list lab.ops` shows one copy, in `/root/ans/collections/ansible_collections`, at 1.1.0: the version the requirements file names is the version the play used.

```quiz
question: "A colleague's ctl has lab.ops 1.0.0 in the project's collections folder. What happens when they run this site.yml?"
choices:
  - text: "The role stops before its first task: motd_contact isn't in 1.0.0's argument specs"
    correct: true
    why: "Role argument validation runs first and fails on an option the role doesn't declare, which is why the pin matters."
  - text: "It runs, and simply leaves out the Contact line"
    why: "Without argument specs that would happen silently; with them, Ansible refuses the unknown option."
  - text: "Ansible fetches 1.1.0 from Galaxy"
    why: "ansible-playbook never installs collections; only ansible-galaxy does, and this site has no Galaxy to fetch from."
```

## Implementation notes

- **`frr.frr` is deprecated.** Its maintainers marked it end of life in December 2025; its documentation says it is not supported with ansible-core later than 2.17, and Ansible's community package dropped it in Ansible 11. It still worked with ansible-core 2.19.11 for everything `ans-play-network` does, which is why it is pinned here. A pin is also the record of that choice: when it stops working, the requirements file says which version was last tested.
- **No Galaxy server.** `ctl`'s collections were installed when its image was built. A site without Internet usually runs its own collection server (Pulp, or a private automation hub) and points `ansible-galaxy` at it with `[galaxy] server_list` in `ansible.cfg`.
- **`sudoers` and `--diff`.** `community.general.sudoers` doesn't show a diff of the rule file, so `--check --diff` reports only that it would change.

## Summary

- A collection is a package of Ansible content with one version number. A module's fully qualified collection name says exactly which collection the module comes from, whatever else is installed.
- Ansible looks for collections in the folders of its search path. Here those are the project's own folder and the shared folder that the control node's image filled.
- You wrote a requirements file that pins the six collections the series uses to exact versions. The offline install then found nothing to do, which proves that the file describes the control node.
- A pin says "exactly what we tested". A version range relies on the promise of semantic versioning that only a new major number breaks what worked before.
- You replaced the SSH password with a key pair and gave the web admins one command as root, with modules from two more collections. Sudo still asks the automation account for its password, so that one stays.
- You installed the team's own collection from a release tarball into the project, so the project holds the version it was tested with and another project can use a different one.
- A role with argument specs checks the variables it is given before its first task, and stops the play if they don't match.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Collection | a package of modules, roles, plugins and documentation, released together with one version number | Collections and fully qualified names |
| Fully qualified collection name (FQCN) | a name in three parts, namespace, collection and content, that names one piece of content in one collection | Collections and fully qualified names |
| Ansible Galaxy | the public collection server on the Internet | Where collections live, and who installs them |
| Offline install | an install that uses only what is already on the control node and never contacts a server | Where collections live, and who installs them |
| Requirements file | the list of collections a project needs, with their versions and where they come from | A requirements file |
| Pin | an exact version for a collection | A requirements file |
| Semantic versioning | a rule that gives the major, minor and patch numbers of a version a meaning | A requirements file |
| Key pair | a private key that stays on the control node and a public key placed on each server | Part 2 — Modules from two more collections |
| Sudoers rule | a rule that says who may run which command as root | Part 2 — Modules from two more collections |
| Lookup plugin | code that runs on the control node and returns a value, here a file's text | Part 2 — Modules from two more collections |
| Argument specs | the list of options a role accepts and their types, checked before its first task | Part 3 — The team's own collection, at a pinned version |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ans-play-collections
```

## Security lens

- **Collections are code you run as root.** Every module in a collection runs on your servers with `become`. Pin versions, install from a source you control, and read the changelog before raising a pin. `ansible-galaxy` can verify signed collections (`signatures:` in the requirements file, or `ansible-galaxy collection verify`).
- **The private key.** `/root/.ssh/id_ed25519` now opens every server's `ansible` account. It has no passphrase, so that a scheduled run can use it. Keep it only on `ctl`, readable only by root, and give the servers' `authorized_keys` a `from="192.168.0.10"` option so it is accepted only from `ctl`.
- **A narrow `sudo` rule.** `webadmins` may run exactly one command as root. Listing a command with its arguments matters: a rule for `/usr/bin/systemctl` alone would allow every `systemctl` command, including `systemctl edit`, which opens an editor as root.
- **Who logged in.** With keys, each server's SSH log names the key's fingerprint at each login, so you can tell `ctl`'s key from a person's.

## Further consideration

1. Pinning every collection exactly means someone must raise the pins. How often, and how would you test a raise before it reaches production?
2. `lab.ops` is installed per project, the network collections once for all of `ctl`. Which way would you choose for a team with ten projects, and why?
3. The `sudo` password is still in plain text, and `ctl`'s key works from anywhere. Which of the two would you fix first?

## Background

**Why collections were split off.** Collections weren't always there. The porting guide for Ansible 2.10 says
that in that release "many plugins and modules have migrated to Collections on Ansible Galaxy", and that since
then Ansible "consists of two parts", the engine and the collections (Ansible docs, "Ansible 2.10 Porting
Guide"). The guide gives no reason, but the ansible-base 2.10 release announcement does: the split was "to
decouple Ansible engine releases from Ansible content releases", so that "the collections can be released on
independent timelines"
([Ansible forum, 13 August 2020](https://forum.ansible.com/t/new-release-ansible-base-2-10-0/33609)).

Jeff Geerling's notes from the AnsibleFest Atlanta 2019 contributor summit, dated 24 September 2019, add
the background: the backlog of issues and pull requests "has been growing at an increasing rate over
time", and the move starts with modules and plug-ins "because major Ansible contribution and support
issues currently revolve around them"
([Geerling, 2019](https://www.jeffgeerling.com/blog/2019/notes-ansiblefest-atlanta-2019-ansible-contributor-summit/)).

**The install command.** The ansible-galaxy command is older than collections. Release 1.4.2 of Ansible, on
18 December 2013, says only "Add the ansible-galaxy command"
([Ansible 1.x changelog](https://github.com/ansible/ansible/blob/stable-1.9/CHANGELOG.md)), long before the
2.10 split described above.

**Semantic versioning.** The specification was "originally authored by Tom Preston-Werner"
([Semantic Versioning 2.0.0](https://semver.org/)).

## Reference

- [Ansible glossary, FQCN](https://docs.ansible.com/projects/ansible/latest/reference_appendices/glossary.html#term-Fully-Qualified-Collection-Name-FQCN): fully qualified collection names (Concepts)
- [`ansible.builtin` collection](https://docs.ansible.com/projects/ansible/latest/collections/ansible/builtin/index.html): the modules that ship with ansible-core (Concepts)
- [Ansible configuration, COLLECTIONS_PATHS](https://docs.ansible.com/projects/ansible/latest/reference_appendices/config.html#collections-paths): the colon-separated search path (Concepts)
- [Ansible docs, Listing collections](https://docs.ansible.com/projects/ansible/latest/collections_guide/collections_listing.html#collections-listing): `ansible-galaxy collection list` (Part 1)
- [Ansible docs, requirements file](https://docs.ansible.com/projects/ansible/latest/collections_guide/collections_installing.html#collection-requirements-file): `name`, `version`, `type`, `signatures` (Parts 1 and 3)
- [`ansible-galaxy collection install --offline`](https://docs.ansible.com/projects/ansible/latest/cli/ansible-galaxy.html#cmdoption-ansible-galaxy-collection-install-offline): installing without a Galaxy server (Part 1)
- [`ansible.posix.authorized_key`](https://docs.ansible.com/projects/ansible/latest/collections/ansible/posix/authorized_key_module.html#synopsis): adding a public key (Part 2)
- [`community.general.sudoers`](https://docs.ansible.com/projects/ansible/latest/collections/community/general/sudoers_module.html#parameter-validation): `nopassword` and its default, `validation` (Part 2)
- [Ansible docs, Role argument validation](https://docs.ansible.com/projects/ansible/latest/playbook_guide/playbooks_reuse_roles.html#role-argument-validation): `meta/argument_specs.yml`, checked at the start of a role (Part 3)
- [frr.frr on GitHub](https://github.com/ansible-collections/frr.frr): the collection's deprecation notice (Implementation notes)
- [Ansible docs, Ansible 2.10 Porting Guide](https://docs.ansible.com/ansible/latest/porting_guides/porting_guide_2.10.html): plugins and modules migrated to collections in 2.10, Ansible in two parts since then (Background)
- Rick Elrod, [New release: ansible-base 2.10.0](https://forum.ansible.com/t/new-release-ansible-base-2-10-0/33609), Ansible forum, 13 August 2020: the split decouples engine releases from content releases (Background)
- Jeff Geerling, ["Notes from the AnsibleFest Atlanta 2019 Ansible Contributor Summit"](https://www.jeffgeerling.com/blog/2019/notes-ansiblefest-atlanta-2019-ansible-contributor-summit/), 24 September 2019: the growing backlog, why collections start with modules and plug-ins (Background)
- [Ansible 1.x changelog](https://github.com/ansible/ansible/blob/stable-1.9/CHANGELOG.md), stable-1.9 branch: 1.4.2 (18 December 2013) adds the ansible-galaxy command (Background)
- [Ansible docs, Collection galaxy.yml format](https://docs.ansible.com/ansible/latest/dev_guide/collections_galaxy_meta.html): a collection's version "must be compatible with semantic versioning" (Concepts)
- Tom Preston-Werner, [Semantic Versioning 2.0.0](https://semver.org/): the major, minor and patch numbers, "dependency hell", the specification's author (Concepts, Background)
