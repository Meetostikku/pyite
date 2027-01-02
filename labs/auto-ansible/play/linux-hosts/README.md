# Linux servers: packages, users and a service with a handler

## Introduction

**Where we are.** `ans-primer` tells Ansible's story and explains its ideas: a control node that makes
machines match a state written down in playbooks, reaching them over Secure Shell (SSH) with nothing of
Ansible installed on them. This lab starts the hands-on series of the module.

**The problem: servers set up by hand.** A server set up by hand from a list of steps is hard to repeat
exactly, and two servers set up that way rarely end up the same. A playbook replaces the list: you "declare
the desired state" of each server, its packages, its users, its services and their configuration files, and
"Ansible ensures that the system remains in that state". A second run of the same playbook changes nothing
when nothing needs changing
([Introduction to Ansible](https://docs.ansible.com/ansible/latest/getting_started/introduction.html)).

**Where it's used today.** The same documentation names "manage and maintain system configuration" and
"perform zero-downtime rolling updates" among Ansible's common uses, and the modules this lab uses for
packages, users and services ship with ansible-core itself, in `ansible.builtin`.

**Where this lab fits.** This is the first lab of the series `ans-play` in the module `auto-ansible`, after
the readings `ans-primer` and `ans-reading-precedence`. It manages two Debian web servers; `ans-play-collections`
comes next, and the two routers in the topology wait for `ans-play-network`, the last lab of the series.

## Before you start

- `ans-primer`: what Ansible runs where, modules and collections, and what this module adds to `auto-iac`.
- `auto-iac-inventory`: the inventory, groups, `ansible_host`, ad-hoc commands and facts. Not taught again here.
- `auto-iac-templates`: variables, Jinja2 templates and playbooks. Not taught again here.
- `auto-iac-idempotence`: idempotence, `changed`, handlers and check mode, on FRR routers. This lab does the same on Linux servers, where packages, users and services are the things to manage.
- `hardening-ssh-keys` and `linux-packages` are useful background on Secure Shell (SSH) and Debian's package manager. This lab explains what it uses from them.

The lab also assumes you can work at a Linux shell: change folder, read a file, and tell an ordinary user from root.

## Scenario

The team has two new Debian web servers, `srv1` and `srv2`. Until now someone set up each server by hand from a wiki page, and no two servers ended up quite the same. From now on, `ctl` sets them up with one playbook, `site.yml`, in the project `/root/ans`. By the end of this lab, the playbook takes a fresh server to a running web site, and a second run reports that nothing needed doing.

The site has no Internet. `ctl` serves the Debian packages the servers may install from its own signed repository, so the playbook works offline. The servers' usual Debian sources are switched off.

| Node | Platform | Role | Management address |
|---|---|---|---|
| `ctl` | Debian 13, ansible-core 2.19 | the Ansible control node; serves the package repository over the web | `eth1` `192.168.0.10/24` |
| `srv1` | Debian 13 | web server, managed by Ansible | `eth1` `192.168.0.21/24` |
| `srv2` | Debian 13 | web server, managed by Ansible | `eth1` `192.168.0.22/24` |
| `r1` | FRRouting (FRR) 10.4, AS65001 | router (`ans-play-network`) | `eth1` `192.168.0.1/24` |
| `srl1` | Nokia SR Linux 25.10, AS65002 | router (`ans-play-network`) | `e1-1` `192.168.0.2/24` |

All five are on the management local area network (LAN) through the switch `sw1`. `r1` and `srl1` also share the link `r1–srl1` (`10.0.1.0/31`) with a Border Gateway Protocol (BGP) session; they wait for the last lab of the series.

The project already has its inventory (`inventory/hosts.yml`, the group `servers` holds `srv1` and `srv2`) and `ansible.cfg`, which points Ansible at that inventory. `group_vars/servers/main.yml` holds how `ctl` logs in: the account `ansible`, with a test password. Each server has that account, and it may use `sudo`. The password stays in plain text until `ans-play-vault`.

## Concepts for this lab

### What one task does on a Linux server

Ansible is **agentless**: nothing of Ansible is installed on the servers. A *task* is one action, carried out by a *module*, the code that does it; a *play* is a list of tasks for a group of hosts, and a playbook is a file of plays. For each task, on each host, Ansible does the same few things (Ansible docs, "AnsiballZ framework"):

1. It logs in over SSH, here as `ansible` with a password.
2. It finds the server's Python. The first time, it asks the server which Python interpreters it has; the answer is saved as the fact `discovered_interpreter_python` (a *fact* is something Ansible has found out about a host).
3. It copies the module, packed with its arguments into one Python file called an *AnsiballZ* file, into a temporary folder in the account's home.
4. It runs that file with the server's Python. The module does the work and prints its result as JavaScript Object Notation (JSON): `changed` true or false, plus details.
5. It deletes the temporary folder and reads the result.

So a module needs Python on the server, and any library the module uses must be there too. Debian 13 ships Python 3.13 in its base system, so the servers are ready.

### become: running a task as root

The `ansible` account is an ordinary user. Installing a package or writing `/etc/nginx` needs root. `become: true` makes Ansible run the module through a *privilege escalation* method, by default `sudo`, so the module runs as root (Ansible docs, "Understanding privilege escalation"). `sudo` asks for the user's own password; Ansible gives it the value of `ansible_become_password`.

Notice what Ansible doesn't do here: it has no root-access mechanism of its own. The documentation says it
"uses existing privilege escalation systems to execute tasks with root privileges", the same tools a person
at the server would use, so the server's own rules on who may run what as root still apply to Ansible
(Ansible docs, "Understanding privilege escalation"). One word for "run this as another user" covers several
methods, chosen by a setting.

`become` can be set on one task or a whole play. Setting it on the play, as this lab does, is simple; the narrower choice is in the Security lens.

<details class="deeper"><summary>Going deeper: where the become keyword came from</summary>

**One keyword for running as another user.** The single "become" keyword is newer than Ansible itself.
Release 1.9, of 25 March 2015, brought a "new 'Become' system" that handles the existing methods and new
ones, and "Sudo and su have been kept for backwards compatibility"
([Ansible 1.x changelog](https://github.com/ansible/ansible/blob/stable-1.9/CHANGELOG.md)).

</details>

### The play recap

At the end of every run, `ansible-playbook` prints one line per host:

```text
srv1                       : ok=4    changed=3    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

| Count | Means |
|---|---|
| `ok` | tasks that ran and succeeded on this host, **including** those that changed something |
| `changed` | of those, the ones that changed something |
| `unreachable` | Ansible couldn't log in |
| `failed` | tasks that failed |
| `skipped` | tasks a `when:` condition left out |
| `rescued`, `ignored` | failures caught by a `rescue:` block, or allowed with `ignore_errors` |

A playbook that describes the state it wants (a package *present*, a user that *exists*) changes things on the first run and reports `changed=0` on the second. That is idempotence, from `auto-iac-idempotence`, and it is how you know the playbook and the servers agree.

The recap reads this way because of the model under every task. Ansible's introduction puts it in two
sentences: "You declare the desired state of a local or remote system in your playbook," and "Ansible
ensures that the system remains in that state." A playbook is therefore a description, not a script of
steps, and the counts tell you how far each server was from that description when the run began.

The same page lists the payoff as a design principle: when the system is already in the described state, "Ansible
does not change anything, even if the playbook runs multiple times"
([Introduction to Ansible](https://docs.ansible.com/ansible/latest/getting_started/introduction.html)).

## Part 1 — A package from the lab's own repository

### The idea

A server installs packages from a **repository**: a folder on a web server, reached over the Hypertext Transfer Protocol (HTTP), of `.deb` files, an index of them (`Packages`), and a signed summary of that index (`InRelease`). Debian's package manager, Advanced Package Tool (APT), downloads the index, checks the signature with a key it trusts, and only then trusts the packages the index lists. `ctl` serves such a repository at `http://192.168.0.10/debian`, signed with its own key, which is in `/srv/repo/lab-archive.asc`.

To use it, a server needs two files:

- the public key, in `/etc/apt/keyrings/`, where Debian keeps keys for third-party repositories;
- a **sources** file in `/etc/apt/sources.list.d/`, in Debian's deb822 format: one field per line (`sources.list(5)`).

| Field | Here | Means |
|---|---|---|
| `Types` | `deb` | binary packages (`deb-src` would be source packages) |
| `URIs` | `http://192.168.0.10/debian` | where the repository is |
| `Suites` | `lab` | which release folder under `dists/` to read |
| `Components` | `main` | which part of that release |
| `Signed-By` | `/etc/apt/keyrings/lab-archive.asc` | the only key allowed to sign this repository |

Why a key file named in the sources file, and not simply "add the key to APT"? Because a key in APT's
global trust store is trusted for every repository at once.

Debian's guidance for third-party repositories
says the key "MUST NOT be placed in /etc/apt/trusted.gpg.d or loaded by apt-key add", because that would
make the system accept the third party's signatures on all other repositories without their own Signed-By,
Debian's own included. It asks for Signed-By to point to a file, not a fingerprint, and for a key managed
locally to go in /etc/apt/keyrings, "a location only writable by root"
([Debian Wiki, DebianRepository/UseThirdParty](https://wiki.debian.org/DebianRepository/UseThirdParty)).
The playbook follows that advice: one key, one repository, and no other source affected.

Then `ansible.builtin.apt` installs the package. With `update_cache: true` it first refreshes APT's index, like `apt-get update`; with `cache_valid_time: 3600` it does that only if the index is older than 3600 seconds, so a second run doesn't download it again (`apt` module docs). The `apt` module needs the Python library `python3-apt` on the server. When it is missing, ansible-core 2.19's `apt` installs it first, with APT, and `ctl`'s repository carries it for that reason.

The package here is `hello`, GNU's small example program: it prints a greeting, and it is easy to see whether it is there.

```show
title: "One playbook run, on the wire"
text: "Step through what site.yml's tasks do between ctl and srv1. srv2 gets the same, at the same time."
simplifies: "Each SSH session is drawn as one frame each way; the login, the sudo and the module's run take several packets. ctl keeps one SSH connection open per host and reuses it for every task."
simulate:
  - caption: "ctl logs in to srv1 over SSH as ansible and asks which Python it has. The answer, /usr/bin/python3.13, is saved as a fact."
    send: [{path: [ctl, sw1, srv1], label: "SSH: which python?", color: "#1c7ed6"}, {path: [srv1, sw1, ctl], label: "/usr/bin/python3.13", color: "#2b8a3e", at: 0.9}]
  - caption: "For the first task, ctl copies the copy module and its arguments, the key's text and where to put it, as one Python file into a temporary folder on srv1."
    send: [{path: [ctl, sw1, srv1], label: "PUT AnsiballZ_copy.py", color: "#e8590c"}]
  - caption: "become: ctl runs that file through sudo, so it runs as root. The module writes /etc/apt/keyrings/lab-archive.asc and reports changed: true. The temporary folder is deleted."
    send: [{path: [srv1, sw1, ctl], label: "{changed: true}", color: "#2b8a3e"}]
  - caption: "The same for the sources file. Then the apt module runs on srv1 and refreshes APT's index: now srv1 itself talks to ctl, over HTTP, to fetch InRelease and Packages."
    send: [{path: [ctl, sw1, srv1], label: "PUT AnsiballZ_apt.py", color: "#e8590c"}, {path: [srv1, sw1, ctl], label: "GET /debian/dists/lab/InRelease", color: "#c2255c", at: 0.9}]
  - caption: "APT checks InRelease's signature with the key in Signed-By, then downloads hello's .deb from the pool and installs it."
    send: [{path: [srv1, sw1, ctl], label: "GET hello_2.10-5.deb", color: "#c2255c"}]
  - caption: "The module reports changed: true back over SSH. On the next run every one of these tasks finds the state already right and reports ok."
    send: [{path: [srv1, sw1, ctl], label: "{changed: true}", color: "#2b8a3e"}]
```

```show
title: "One run of site.yml, task by task"
text: "Step through Task 1's run as Ansible counts it: each task runs on both servers before the next one starts."
simplifies: "Four tasks on two servers; the SSH sessions and the module copies are left out."
scene:
  type: lanes
  lanes: [srv1, srv2]
  slots: [{facts: Gathering Facts}, {key: copy the signing key}, {sources: write the sources file}, {hello: install hello}]
  from: "ans-play-linux-hosts run, Tasks 1 and 2, ansible-core 2.19.11 on ctl (Dec 21)"
simulate:
  - caption: "Gathering Facts runs first, on both servers at once. It only reads the servers, so it reports ok."
    pins: {now: facts}
    mark: {srv1.facts: {text: read only (ok), tone: ok}, srv2.facts: {text: read only (ok), tone: ok}}
  - caption: "The key isn't on the servers yet, so the copy module writes it and reports changed on each."
    pins: {now: key}
    mark: {srv1.key: {text: written (changed), tone: warn}, srv2.key: {text: written (changed), tone: warn}}
  - caption: "The same for the sources file that points APT at ctl's repository."
    pins: {now: sources}
    mark: {srv1.sources: {text: written (changed), tone: warn}, srv2.sources: {text: written (changed), tone: warn}}
  - caption: "The apt module refreshes the index and installs hello. srv2 happened to answer first: \"changed: [srv2]\", then \"changed: [srv1]\"."
    pins: {now: hello}
    mark: {srv1.hello: {text: installed (changed), tone: warn}, srv2.hello: {text: installed (changed), tone: warn}}
  - caption: "The recap per server: ok=4 changed=3, four tasks and three changes. In Task 2's run the same four tasks find everything already right and each reports ok."
    pins: {now: null}
    mark: {srv1.key: {text: "run 2: ok", tone: ok}, srv2.key: {text: "run 2: ok", tone: ok}, srv1.sources: {text: "run 2: ok", tone: ok}, srv2.sources: {text: "run 2: ok", tone: ok}, srv1.hello: {text: "run 2: ok", tone: ok}, srv2.hello: {text: "run 2: ok", tone: ok}}
```

```show
title: "ctl's management port, live"
text: "Run Task 1 while this card is live: both ctl's SSH sessions to the servers and the servers' HTTP requests for packages cross this link."
live:
  link: ctl:eth1
  filter: tcp port 22 or tcp port 80
```

**Predict.** `hello` is in Debian's own archive too, but the servers' Debian sources are switched off. On `srv1`, `apt-cache policy hello` lists every place APT could install `hello` from. What will it list before Task 1, and what after?

First, check that `ctl` can log in to both servers and run Python there:

```bash on:ctl
cd /root/ans
ansible servers -m ansible.builtin.ping
```

```text
srv1 | SUCCESS => {
    "ansible_facts": {
        "discovered_interpreter_python": "/usr/bin/python3.13"
    },
    "changed": false,
    "ping": "pong"
}
```

`ping` is not the network ping: it is a module that logs in, runs, and answers `pong`. So `pong` means the SSH login and the server's Python both work. Run it with `-vvv` to see every step from the Concepts: `ESTABLISH SSH CONNECTION FOR USER: ansible`, the interpreter search, `PUT … AnsiballZ_ping.py`, and the `rm -f -r` that removes it.

**Task 1.** Write `site.yml`, with a play that makes both servers trust `ctl`'s repository and install `hello` from it, then run it:

```bash on:ctl
cd /root/ans
cat > site.yml <<'YAML'
---
# site.yml: the web servers, from a fresh Debian install to a running site
- name: Web servers
  hosts: servers
  become: true
  tasks:
    - name: Trust the lab archive's signing key
      ansible.builtin.copy:
        src: /srv/repo/lab-archive.asc
        dest: /etc/apt/keyrings/lab-archive.asc
        mode: "0644"

    - name: Use ctl's lab repository
      ansible.builtin.copy:
        dest: /etc/apt/sources.list.d/lab.sources
        content: |
          Types: deb
          URIs: http://192.168.0.10/debian
          Suites: lab
          Components: main
          Signed-By: /etc/apt/keyrings/lab-archive.asc
        mode: "0644"

    - name: Install hello from it
      ansible.builtin.apt:
        name: hello
        state: present
        update_cache: true
        cache_valid_time: 3600
YAML
ansible-playbook site.yml
```

| Line | What it does |
|---|---|
| `hosts: servers` | the play runs on every host in the inventory group `servers` |
| `become: true` | every task in the play runs as root, through `sudo` |
| `ansible.builtin.copy` with `src:` | copies a file from `ctl` (`/srv/repo/lab-archive.asc`) to the server |
| `ansible.builtin.copy` with `content:` | writes the text given here as the file; `\|` starts a YAML (YAML Ain't Markup Language) block that keeps the line breaks |
| `mode: "0644"` | the file's permissions, in quotes so YAML keeps it as text and not as a number |
| `state: present` | the package must be installed; any version will do. `latest` would upgrade it on every run where a newer one exists |

### What happened

```text
TASK [Install hello from it] ***************************************************
changed: [srv2]
changed: [srv1]

PLAY RECAP *********************************************************************
srv1                       : ok=4    changed=3    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
srv2                       : ok=4    changed=3    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

Four tasks ran on each server: *Gathering Facts*, which every play runs first unless told not to, and your three. Three changed something. Run `ansible-playbook site.yml` once more and the recap says `ok=4 changed=0`: the key, the sources file and the package were all already as described, and the index was less than an hour old.

On `srv1`, the Predict's answer:

```on:srv1
apt-cache policy hello
```

```text
hello:
  Installed: 2.10-5
  Candidate: 2.10-5
  Version table:
 *** 2.10-5 500
        500 http://192.168.0.10/debian lab/main arm64 Packages
        100 /var/lib/dpkg/status
```

Before Task 1 it printed nothing at all: APT knew no package of that name, because the only sources on the server were switched off. Now `hello` comes from `ctl`'s repository (`500` is the source's priority, the default) and is installed (`100 /var/lib/dpkg/status` is the installed copy). Run `hello` on `srv1`: it prints `Hello, world!`. Your processor architecture may show as `amd64` instead of `arm64`.

```quiz
question: "Task 1's apt step failed on srv2 with a signature error, and on srv1 it worked. What is the most likely cause?"
choices:
  - text: "srv2's copy of the key, or its Signed-By path, doesn't match the key that signed ctl's InRelease"
    correct: true
    why: "APT checks InRelease against the key named in Signed-By. A missing or different key there makes APT refuse the whole repository."
  - text: "srv2 has no Python, so the module can't run"
    why: "Then the task would fail before apt ran, with a module error, not a signature error; and the ping answered pong."
  - text: "cache_valid_time stopped srv2 from downloading the index"
    why: "It only skips the refresh when the index is less than an hour old. A signature error means the index was downloaded and checked."
```

## Part 2 — A group and a user

### The idea

The web site will belong to a team, not to one person. On Linux that is a **group**: `webadmins`, whose members may edit the site's files. `webadmin` is the first member, the account the team uses to look after the site.

Two modules do it, each describing a state: `ansible.builtin.group` makes sure the group exists, and `ansible.builtin.user` makes sure the account exists with the settings given. The setting that catches people out is `groups:` with `append:` (`user` module docs):

| `groups: [webadmins]` with | The user ends up in |
|---|---|
| `append: true` | `webadmins` **and** every group they were already in |
| `append: false` (the default) | `webadmins` only, besides their own primary group (the one the account was created with): Ansible removes them from every other group |

`append: false` makes the list the whole truth. That is right for an account Ansible owns completely, and a nasty surprise for an account someone else also adds groups to: each run takes away what they added. The module's docs say that from ansible-core 2.21, `append` must be given whenever `groups` is, so the choice is always written down.

```show
title: "groups: with append: true or false"
text: "Step through the user task for webadmin on srv1, after a colleague added webadmin to the adm group by hand."
simplifies: "srv1 only, and the user task's lines only. The append: false run is a throwaway copy of site.yml, run on purpose; uid and gid are cut from the table."
scene:
  - {type: terminal, host: "root@ctl: /root/ans", prompt: "#", from: "ans-play-linux-hosts run after Task 2, ansible-core 2.19.11 (Dec 21)"}
  - {type: table}
tables:
  "srv1: id webadmin":
    columns: [group, "how it got there"]
    rows: []
simulate:
  - caption: "After Task 2: useradd gave webadmin a primary group of the same name, and the module added webadmins."
    run:
      cmd: ansible srv1 -m ansible.builtin.command -a "id webadmin"
      out: "uid=1001(webadmin) gid=1002(webadmin) groups=1002(webadmin),1001(webadmins)"
      hl: {"1001(webadmins)": info}
    tables: {"srv1: id webadmin": {set: [[webadmin, "useradd (primary)"], [webadmins, "site.yml"]]}}
  - caption: "A colleague runs usermod -aG adm webadmin on srv1, so webadmin may read the system logs."
    run:
      cmd: 'ansible srv1 -b -m … -a "usermod -aG adm webadmin"; ansible srv1 -m … -a "id webadmin"'
      out: "uid=1001(webadmin) gid=1002(webadmin) groups=1002(webadmin),4(adm),1001(webadmins)"
      hl: {"4(adm)": warn}
    tables: {"srv1: id webadmin": {set: [[adm, "by hand"]]}}
  - caption: "The next run, with append: true: webadmins is already there, so the task reports ok and adm stays."
    run:
      cmd: ansible-playbook site.yml --limit srv1
      out: |
        TASK [The webadmin user, a member of webadmins] ********************************
        ok: [srv1]
      hl: {"ok: [srv1]": ok}
    mark: {"srv1: id webadmin": {adm: ok}}
  - caption: "The same task with append: false: the list in the playbook is the whole truth. The module takes adm away and reports changed."
    run:
      cmd: ansible-playbook site-append-false.yml --limit srv1
      out: |
        TASK [The webadmin user, a member of webadmins] ********************************
        changed: [srv1]
      hl: {"changed: [srv1]": warn}
    tables: {"srv1: id webadmin": {del: [adm]}}
  - caption: "id confirms it: adm is gone. The run after that reports ok again, until someone adds the group back by hand."
    run:
      cmd: ansible srv1 -m ansible.builtin.command -a "id webadmin"
      out: "uid=1001(webadmin) gid=1002(webadmin) groups=1002(webadmin),1001(webadmins)"
      hl: {"groups=1002(webadmin),1001(webadmins)": warn}
```
**Predict.** After Task 2, `id webadmin` lists the user's groups. Which groups will it show, and which of them did Ansible ask for?

**Task 2.** Add the group and the user to the play, and run it:

```bash on:ctl
cd /root/ans
cat >> site.yml <<'YAML'

    - name: The webadmins group
      ansible.builtin.group:
        name: webadmins
        state: present

    - name: The webadmin user, a member of webadmins
      ansible.builtin.user:
        name: webadmin
        comment: Web site administrator
        groups: [webadmins]
        append: true
        shell: /bin/bash
YAML
ansible-playbook site.yml
```

| Line | What it does |
|---|---|
| `cat >> site.yml` | `>>` adds to the end of the file. The tasks are indented four spaces, so they join the play's `tasks:` list |
| `comment:` | the account's description, a field of its line in `/etc/passwd` |
| `groups: [webadmins]` | supplementary groups, as a YAML list |
| `shell: /bin/bash` | the login shell. The site's admins log in with it; an account only a program uses would get `/usr/sbin/nologin` |

The group task comes first on purpose: tasks run in order, and the user task would fail if `webadmins` didn't exist yet.

### What happened

The recap shows `changed=2` on each server: the group and the user. The other four tasks were `ok`. Ask both servers at once:

```bash on:ctl
cd /root/ans
ansible servers -m ansible.builtin.command -a "id webadmin"
```

```text
srv2 | CHANGED | rc=0 >>
uid=1001(webadmin) gid=1002(webadmin) groups=1002(webadmin),1001(webadmins)
srv1 | CHANGED | rc=0 >>
uid=1001(webadmin) gid=1002(webadmin) groups=1002(webadmin),1001(webadmins)
```

`webadmin` is the primary group, which `useradd` makes; `webadmins` is the one Ansible asked for. The numbers match on both servers only because both started from the same image and got the same tasks in the same order; Ansible doesn't promise that. Where numbers must match, give `uid:` and `gid:`.

`command` says `CHANGED` because Ansible can't know whether a command changed anything, so it assumes it did. For a read-only command in a playbook, `changed_when: false` says otherwise; `ans-play-testing` shows the linter asking for it.

```quiz
question: "A playbook manages the account deploy with groups: [www-data] and no append. Someone adds deploy to docker by hand. What happens at the next run?"
choices:
  - text: "The user module removes deploy from docker and reports changed"
    correct: true
    why: "Without append the default is false: the list is the whole set of supplementary groups, so any other group is removed."
  - text: "Nothing, because the user already exists"
    why: "The module compares every setting given, not only whether the account exists, and groups is one of them."
  - text: "The run fails, because the groups don't match"
    why: "A difference is not an error: the module changes the account to match and reports changed."
```

## Part 3 — A templated service, a handler, and a run that changes nothing

### The idea

Now the web site. Three pieces describe it:

- **data**, in `group_vars/servers/web.yml`: the port and the site's title, the same for every server;
- **templates**: the nginx configuration and the home page, rendered for each server from that data (`auto-iac-templates`);
- **the service**: nginx must run now and start again at every boot.

nginx reads its configuration only when it starts or reloads. So after the configuration file changes, nginx must reload, and only then. A **handler** is a task that runs only when another task *notifies* it, and only if that task reported `changed`. It runs once, at the end of the play's tasks, however many tasks notified it (Ansible docs, "Handlers"). You used one on FRR in `auto-iac-idempotence`.

If a later task fails, the play stops and the notified handler doesn't run; `--force-handlers` runs it anyway (Ansible docs, "Handlers and failure").

Why wait until the end? Picture three tasks that each change part of nginx's setup, each notifying the
same reload. The handlers page gives the reasoning: "Sometimes you want a task to run only when a change is
made on a machine," and because handlers run after the tasks section finishes, "the handler only runs once,
regardless of how many tasks notify it" (Ansible docs, "Handlers"). So nginx reloads once, with all three
changes in place.

Two more rules come with that design. Handlers run "in the order they are defined in the handlers section",
not in the order tasks notified them. And a failure before the end loses the reload, which is why the option
to force handlers exists.

<details class="deeper"><summary>Going deeper: where the option to force handlers came from</summary>

**Forcing handlers.** The option to run notified handlers after a failure is older than it looks: release
1.6, of 5 May 2014, added it "to run handlers even if tasks result in failures"
([Ansible 1.x changelog](https://github.com/ansible/ansible/blob/stable-1.9/CHANGELOG.md)).

</details>

`ansible.builtin.systemd_service` talks to systemd, Linux's service manager. Two settings, two different questions:

| Setting | Question | Like |
|---|---|---|
| `state: started` | is it running now? | `systemctl start nginx` |
| `enabled: true` | will it start at the next boot? | `systemctl enable nginx` |
| `state: reloaded` (the handler) | re-read the configuration, without dropping connections | `systemctl reload nginx` |

nginx is installed on the servers but switched off: neither running nor enabled.

```show
title: "Two runs of site.yml"
text: "Step through the first and second run of the finished playbook, then a preview of a port change, task by task on srv1."
simplifies: "srv1 only; srv2 does the same at the same time. Gathering Facts and the six tasks from Tasks 1 and 2, all ok, are counted in the recaps but not drawn. The preview's diff is trimmed to the changed line."
scene:
  type: lanes
  lanes: [{run1: run 1}, {run2: run 2}, {preview: 8088 preview}]
  slots: [{dir: site folder}, {page: home page}, {conf: nginx configuration}, {svc: keep nginx running}, {handler: Reload nginx (handler)}]
  from: "ans-play-linux-hosts, ansible-core 2.19.11 on ctl (What happened, Part 3)"
simulate:
  - caption: "Run 1. The four new tasks each change something: the folder, the home page and the nginx configuration are written, and nginx is started and enabled."
    pins: {now: svc}
    mark: {run1.dir: {text: changed, tone: warn}, run1.page: {text: changed, tone: warn}, run1.conf: {text: changed, tone: warn}, run1.svc: {text: changed, tone: warn}}
  - caption: "The configuration task changed, so it notified the handler. The handler waits until every task is done, then runs once: \"RUNNING HANDLER [Reload nginx]\". The recap says ok=11 changed=5."
    pins: {now: handler}
    mark: {run1.handler: {text: ran (changed), tone: warn}}
  - caption: "Run 2. Every task finds the server already as described and reports ok. Nothing notified the handler, so it doesn't run at all: ok=10 changed=0."
    pins: {now: handler}
    mark: {run2.dir: {text: ok, tone: ok}, run2.page: {text: ok, tone: ok}, run2.conf: {text: ok, tone: ok}, run2.svc: {text: ok, tone: ok}, run2.handler: {text: not run, tone: muted}}
  - caption: "A preview with web_port 8088, --check --diff: only the configuration would change, \"-    listen 8080;\" and \"+    listen 8088;\". Only it would notify the handler, and check mode writes nothing."
    pins: {now: conf}
    mark: {preview.dir: {text: ok, tone: ok}, preview.page: {text: ok, tone: ok}, preview.conf: {text: would change, tone: warn}, preview.svc: {text: ok, tone: ok}, preview.handler: {text: would run, tone: info}}
```

**Predict.** In the first run, how many tasks will report `changed` on each server, counting the handler? In the second?

**Task 3.** Add the site's data and templates, the four tasks and the handler, then run the playbook twice:

```bash on:ctl
cd /root/ans
cat > group_vars/servers/web.yml <<'YAML'
---
# The web site, the same on every server
web_port: 8080
site_title: Lab web
YAML
cat > templates/site.conf.j2 <<'J2'
# {{ ansible_managed }}
server {
    listen {{ web_port }};
    root /var/www/site;
    index index.html;
}
J2
cat > templates/index.html.j2 <<'J2'
<h1>{{ site_title }}</h1>
<p>Served by {{ inventory_hostname }}</p>
J2
cat >> site.yml <<'YAML'

    - name: The site's folder, owned by the web admins
      ansible.builtin.file:
        path: /var/www/site
        state: directory
        owner: webadmin
        group: webadmins
        mode: "2775"

    - name: The home page
      ansible.builtin.template:
        src: templates/index.html.j2
        dest: /var/www/site/index.html
        owner: webadmin
        group: webadmins
        mode: "0664"

    - name: The nginx configuration for the site
      ansible.builtin.template:
        src: templates/site.conf.j2
        dest: /etc/nginx/conf.d/site.conf
        mode: "0644"
      notify: Reload nginx

    - name: Keep nginx running, now and at every boot
      ansible.builtin.systemd_service:
        name: nginx
        state: started
        enabled: true

  handlers:
    - name: Reload nginx
      ansible.builtin.systemd_service:
        name: nginx
        state: reloaded
YAML
ansible-playbook site.yml
ansible-playbook site.yml
```

| Line | What it does |
|---|---|
| `# {{ ansible_managed }}` | a comment saying the file is managed by Ansible, so whoever opens it on the server knows hand edits will be overwritten |
| `{{ inventory_hostname }}` | the host's name in the inventory: `srv1` or `srv2`, so each server's page says which one it is |
| `mode: "2775"` | the folder's permissions; the leading `2` (setgid) makes new files in it belong to `webadmins` |
| `/etc/nginx/conf.d/site.conf` | Debian's nginx reads every `*.conf` in `conf.d/` |
| `notify: Reload nginx` | when this task reports `changed`, the handler with exactly that name runs at the end of the play |
| `handlers:` | at the same indentation as `tasks:`: the play's handlers |

### What happened

The first run, trimmed:

```text
TASK [The nginx configuration for the site] ************************************
changed: [srv1]
changed: [srv2]

TASK [Keep nginx running, now and at every boot] *******************************
changed: [srv1]
changed: [srv2]

RUNNING HANDLER [Reload nginx] *************************************************
changed: [srv1]
changed: [srv2]

PLAY RECAP *********************************************************************
srv1                       : ok=11   changed=5    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
srv2                       : ok=11   changed=5    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

and the second:

```text
PLAY RECAP *********************************************************************
srv1                       : ok=10   changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
srv2                       : ok=10   changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

In the first run the four new tasks changed something, and the handler ran because the configuration task notified it: five changes, eleven tasks counting *Gathering Facts* and the handler. In the second run there are ten tasks, not eleven: nothing notified the handler, so it didn't run at all. **Tests** → *Run site.yml twice and compare* runs both and prints both recaps, and *The web page on both servers* fetches each page:

```text
== srv1
<h1>Lab web</h1>
<p>Served by srv1</p>
```

The handler ran right after nginx had started, so here the reload did nothing new. Its job is the next change.

**What if.** Preview a port change before making it. `--check` runs every task without changing anything, and `--diff` prints what each file would become (`auto-iac-idempotence`):

```bash on:ctl
cd /root/ans
sed -i 's/^web_port: 8080/web_port: 8088/' group_vars/servers/web.yml
ansible-playbook site.yml --check --diff
sed -i 's/^web_port: 8088/web_port: 8080/' group_vars/servers/web.yml
```

```text
TASK [The nginx configuration for the site] ************************************
--- before: /etc/nginx/conf.d/site.conf
+++ after: /root/.ansible/tmp/ansible-local-1199jded_gyw/tmp0wb4r56w/site.conf.j2
@@ -1,6 +1,6 @@
 # Ansible managed
 server {
-    listen 8080;
+    listen 8088;
```

Only the configuration task would change, so only it would notify the handler: `changed=2` per server, and still nothing actually changed. The second `sed` puts the port back.

```quiz
question: "site.yml's configuration task changes, then the next task fails on srv1. What happens to nginx on srv1?"
choices:
  - text: "The handler doesn't run, so nginx keeps its old configuration until a later run or --force-handlers"
    correct: true
    why: "Handlers run at the end of the play's tasks. A failure stops the play for that host before then, and by default its notified handlers are dropped."
  - text: "The handler runs at once, right after the configuration task"
    why: "Handlers wait for the end of the tasks; meta: flush_handlers would run them earlier, and site.yml doesn't have it."
  - text: "The handler runs at the end anyway, because it was notified"
    why: "Only with --force-handlers or force_handlers: true in the play."
```

```quiz
question: "Why does the second run show ok=10 when the first showed ok=11?"
choices:
  - text: "The handler only runs when notified, and in the second run no task changed, so it didn't run"
    correct: true
    why: "The recap counts the tasks that ran. A handler that nobody notified is not run, so it isn't counted."
  - text: "One task was skipped"
    why: "Then skipped would be 1; it's 0 in both runs."
  - text: "Gathering Facts is only counted the first time"
    why: "Facts are gathered at the start of every play, in every run."
```

## Implementation notes

- **`python3-apt` is not in Debian's base system.** `ansible.builtin.apt` imports it on the server. ansible-core 2.19 installs it itself when it's missing (the module's `auto_install_module_deps`, on by default), with APT, so the repository the server uses must have it. `ctl`'s repository does; a site whose mirror leaves it out sees `apt` fail on a fresh server with no candidate for `python3-apt`.
- **`Enabled: no`.** The servers' Debian sources file, `/etc/apt/sources.list.d/debian.sources`, has `Enabled: no` added, a deb822 field that switches a source off without deleting it. Without it, `update_cache` would try Debian's servers on the Internet and fail.
- **`host_key_checking = False`** in `ansible.cfg` is a lab-only shortcut: the servers get new SSH host keys on every deploy. The Security lens says what it costs.
- Red Hat family servers use `ansible.builtin.dnf` and `.repo` files instead; `ansible.builtin.package` picks the system's package manager but takes only the arguments they share.

## Summary

- Ansible installs nothing on the servers. For each task it logs in over SSH, copies the module across as one Python file, runs it with the server's own Python, reads the result and deletes the file.
- A task that needs root runs through the server's existing privilege escalation tool, by default sudo, so the server's own rules on who may run what as root still apply.
- You pointed both servers at the control node's signed repository with two files, a public key and a sources file. The Signed-By field ties that key to that one repository, so no other source is affected.
- You created a group and a user by describing them. With append set to true, the user keeps the groups they already had; with the default, false, Ansible removes them from every group not in the list.
- You deployed a templated nginx site and kept the service both running now and enabled at boot, which are two separate settings.
- A handler runs only when a task that notifies it reports a change, and only once, after the play's tasks. If a later task fails first, the handler doesn't run unless you force it.
- The second run reported no changes, which is how you know the playbook and the servers agree. The handler was not counted then, because nothing notified it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Agentless | nothing of Ansible is installed on the managed servers | What one task does on a Linux server |
| AnsiballZ file | a module and its arguments packed into one Python file, copied to the server and run there | What one task does on a Linux server |
| Privilege escalation | running a task as another user, here root, through a tool such as sudo | become: running a task as root |
| Play recap | the line per host, at the end of a run, that counts what the tasks reported | The play recap |
| Idempotence | a second run finds the described state already there and changes nothing | The play recap |
| Repository | a folder of packages on a web server, with an index and a signed summary of that index | Part 1 — A package from the lab's own repository |
| Signed-By | the field of a sources file that names the only key allowed to sign that repository | Part 1 — A package from the lab's own repository |
| Append | the user setting that decides whether listed groups are added to, or replace, the ones a user has | Part 2 — A group and a user |
| Template | a file rendered for each server from the playbook's data | Part 3 — A templated service, a handler, and a run that changes nothing |
| Handler | a task that runs only when another task notifies it and reported a change | Part 3 — A templated service, a handler, and a run that changes nothing |
| Check mode | a run that goes through every task without changing anything; diff adds what each file would become | Part 3 — A templated service, a handler, and a run that changes nothing |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ans-play-linux-hosts
```

## Security lens

- **Host keys.** With `host_key_checking = False`, `ctl` would log in to any machine that answered on `192.168.0.21`, and give it the password. In production, collect the servers' host keys once (`ssh-keyscan`, checked against the server's console) into `known_hosts` and leave the check on.
- **Passwords.** The SSH and `sudo` passwords are in plain text in `group_vars/servers/main.yml`. The next two labs replace the login password with a key and encrypt the `sudo` password with Ansible Vault.
- **Least privilege.** `become: true` on the whole play runs every task as root. Put `become` on the tasks that need it; a task that only reads doesn't. The `ansible` account's `sudo` rule allows everything; a narrower rule for a team appears in `ans-play-collections`.
- **Signed packages.** `Signed-By` limits the repository to one key, so another key that APT trusts can't sign packages for it. Keep the repository's private key off the servers: here it lives only on `ctl`.
- **Logs.** Every `sudo` the playbook runs is logged by `sudo` on the server, with the command. That log is how you tell a scheduled Ansible run from someone using the same account by hand.

## Further consideration

1. `state: present` keeps `hello` at whatever version is installed. When would you pin an exact version instead, and how would you roll a new version out to one server first?
2. The play sets up the servers in parallel. How would you change it so `srv2` is only touched after `srv1`'s site answers again? (Ansible's `serial:` keyword is one place to start.)
3. A colleague edits `/etc/nginx/conf.d/site.conf` on `srv1` by hand. What does the next run of `site.yml` do, and how would you find out about the edit before that run?

   <details class="deeper"><summary>Answer</summary>

   The configuration task finds that the file is no longer what the template renders, so it writes the
   template's version again and reports a change. The hand edit is lost, and the handler reloads nginx. To see
   the edit first, run the playbook in check mode with diff, as in Part 3's What if: it prints the lines that
   would change and changes nothing.

   </details>

## Reference

- [Introduction to Ansible](https://docs.ansible.com/ansible/latest/getting_started/introduction.html): "declare the desired state", "Ansible ensures that the system remains in that state", nothing changes on repeated runs (Introduction; Concepts: the play recap); the common use cases "manage and maintain system configuration" and "perform zero-downtime rolling updates" (Introduction)
- [Ansible 1.x changelog](https://github.com/ansible/ansible/blob/stable-1.9/CHANGELOG.md), stable-1.9 branch: 1.6 (5 May 2014) the option to force handlers; 1.9 (25 March 2015) the new "Become" system, sudo and su kept for backward compatibility (Going deeper folds in Concepts and Part 3)
- [Debian Wiki, DebianRepository/UseThirdParty](https://wiki.debian.org/DebianRepository/UseThirdParty): third-party keys not in trusted.gpg.d or apt-key, why, Signed-By pointing to a file, keys in /etc/apt/keyrings writable only by root (Part 1)
- [Ansible docs, AnsiballZ framework](https://docs.ansible.com/projects/ansible/latest/dev_guide/developing_program_flow_modules.html#ansiballz-framework): how a module is copied to a host, run with its Python and removed (Concepts)
- [Ansible docs, Understanding privilege escalation](https://docs.ansible.com/projects/ansible/latest/playbook_guide/playbooks_privilege_escalation.html#become-command-line-options): `become`, `sudo` as the default method, `ansible_become_password`, "uses existing privilege escalation systems" (Concepts)
- [`ansible.builtin.apt`](https://docs.ansible.com/projects/ansible/latest/collections/ansible/builtin/apt_module.html#requirements): `python3-apt`, `update_cache`, `cache_valid_time` in seconds, `state` (Part 1)
- [Debian `sources.list(5)`, deb822 format](https://manpages.debian.org/trixie/apt/sources.list.5.en.html#DEB822-STYLE_FORMAT): `Types`, `URIs`, `Suites`, `Components`, `Signed-By`, `Enabled` (Part 1)
- [`ansible.builtin.user`](https://docs.ansible.com/projects/ansible/latest/collections/ansible/builtin/user_module.html#parameter-append): `groups`, `append` and its default (Part 2)
- [Ansible docs, Handlers](https://docs.ansible.com/projects/ansible/latest/playbook_guide/playbooks_handlers.html#controlling-when-handlers-run): when handlers run, why they exist, once however many tasks notify, in the order defined (Part 3)
- [Ansible docs, Handlers and failure](https://docs.ansible.com/projects/ansible/latest/playbook_guide/playbooks_error_handling.html#handlers-and-failure): notified handlers after a failure, `--force-handlers` (Part 3)
- [`ansible.builtin.systemd_service`](https://docs.ansible.com/projects/ansible/latest/collections/ansible/builtin/systemd_service_module.html): `state` and `enabled` (Part 3)
- [Ansible docs, Check mode and diff mode](https://docs.ansible.com/projects/ansible/latest/playbook_guide/playbooks_checkmode.html#check-mode-dry): `--check --diff` (Part 3)
