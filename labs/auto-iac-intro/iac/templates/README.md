# Templates and variables: rendering FRR configuration

## Introduction

**Where this lab starts.** The reading `auto-iac-primer` tells this module's story: how systems are
described in files and a program makes them match. In `auto-iac-inventory`, Ansible learned which routers
exist and how to reach them. This lab gives them their first real configuration.

**The problem this lab solves.** Three routers' configurations share one structure and differ only in their
values: which address, which neighbor. Typed out three times, the copies drift apart, and a fix to the
structure has to be made three times. The answer is to keep the values as data and the structure as one
**template**, and let a program combine them into each router's file.

**Where Jinja2 came from.** Ansible fills its templates with Jinja2, a general template engine for Python.
Version 2.0 was released on July 17, 2008 ([Jinja2 release history](https://pypi.org/project/Jinja2/#history)).
Its documentation says the template syntax "is heavily inspired by Django and Python" ([Jinja: Template Designer Documentation](https://jinja.palletsprojects.com/en/stable/templates/)).
The name is a pun the project explains in its list of frequently asked questions (FAQ): a jinja is a Japanese Shinto shrine, and "temple and
template share a similar English pronunciation" ([Jinja FAQ](https://jinja.palletsprojects.com/en/stable/faq/)).

**Where FRR came from.** The routing software the template writes for, FRRouting (FRR), itself began as a
fork: Packet Pushers reported in April 2017 that Quagga contributors including Cumulus Networks, 6WIND and
BigSwitch Networks had split off to form the FRR community, and Rivers of Cumulus Networks said "we had a
backlog of 3,000 patches" ([Packet Pushers, 2017](https://packetpushers.net/free-range-routing-project-forks-quagga/)).

**Where this lab fits.** It is the second of the seven labs of the `auto-iac` series, in the module "Ansible
and OpenTofu, first steps". It follows `auto-iac-inventory`, and `auto-iac-idempotence` comes next: it makes
the playbook written here report only real changes.

## Before you start

- `auto-iac-inventory`: the inventory, ad-hoc commands and facts on `controller`.

You also need to know that every router interface has an address with a prefix length, that a loopback is an address on the router itself, and how to create and edit files in a Linux shell.

## Scenario

Ansible can now reach `r1`, `r2` and `r3`. Their fabric links are still unaddressed. In this lab you work in four steps:

1. Describe each router as data: its loopback and its links.
2. Write one template that turns that data into an FRR configuration.
3. Look at the result on `controller`.
4. Push it to the routers and make FRR run it.

| Node | Loopback (`lo`) | `eth2` | `eth3` | Management (`eth1`) |
|---|---|---|---|---|
| `r1` | `10.255.0.1/32` | `10.0.1.0/31` → `r2` | `10.0.3.0/31` → `r3` | `192.168.0.1` |
| `r2` | `10.255.0.2/32` | `10.0.1.1/31` → `r1` | `10.0.2.0/31` → `r3` | `192.168.0.2` |
| `r3` | `10.255.0.3/32` | `10.0.2.1/31` → `r2` | `10.0.3.1/31` → `r1` | `192.168.0.3` |
| `controller` | — | — | — | `192.168.0.10` |

## Concepts for this lab

### Data, template, configuration

A router's configuration mixes two things. **Structure** is the same everywhere: every interface block has a description and an address, and every router has a hostname. **Values** differ per router: which address, which neighbor. Writing three configurations by hand repeats the structure three times, and the copies drift apart. Infrastructure as code separates them:

```mermaid
flowchart LR
  G["group_vars/routers.yml<br/>(same for all)"] --> T{"templates/frr.conf.j2<br/>(structure)"}
  H["host_vars/r1.yml<br/>(r1's values)"] --> T
  T --> C["frr.conf for r1"]
```

Change a value and only that router's output changes; fix the structure once and every router gets the fix.

### Variables and where they come from

An Ansible **variable** is a name with a value, available to templates and tasks. Ansible looks for them in many places and merges them in a fixed order of **precedence**. When two places set the same name, the later one in this list wins. The full list has 22 levels; these are the ones this series uses:

| Where | Example here | Applies to |
|---|---|---|
| role defaults (lab 4) | `roles/frr/defaults/main.yml` | hosts using the role |
| `group_vars/<group>.yml` | `group_vars/routers.yml` | every host in the group |
| host variables in the inventory | `ansible_host` in `inventory.yml` | one host |
| `host_vars/<host>.yml` | `host_vars/r1.yml` | one host |
| facts | `ansible_eth1` | one host, gathered |
| play variables, `vars_files` (lab 4) | `../fabric.yml` | the hosts of that play |
| extra variables | `ansible-playbook … -e log_level=debugging` | everything, always wins |

`group_vars/` and `host_vars/` are folders next to the inventory (or the playbook), with one YAML Ain't Markup Language (YAML) file per group or host, named after it. Ansible loads them by name; nothing has to include them.

### Jinja2 templates

A **template** is a text file with placeholders that Jinja2, a Python template language, fills in. Three kinds of markup are all you need:

| Markup | Meaning | Example |
|---|---|---|
| `{{ name }}` | insert a value | `hostname {{ inventory_hostname }}` |
| `{% for x in list %}` … `{% endfor %}` | repeat a block | one `interface` block per item in `interfaces` |
| `{{ x \| filter }}` | transform a value | `{{ name \| upper }}` |

`inventory_hostname` is a *magic variable*: a variable Ansible sets itself, and "cannot be set directly by the user" ([Ansible: Special Variables](https://docs.ansible.com/ansible/latest/reference_appendices/special_variables.html)). It holds the host's name in the inventory (`r1`). `ansible_managed` is a string meant to go at the top of generated files, so whoever opens the file on the router knows not to edit it by hand. An undefined variable is an error, not an empty string, so a typo stops the run instead of producing a half-written configuration.

Jinja2 was not written for networks. It is a general Python template engine. Its FAQ sets the rule this module follows: "you should try to remove as much logic from templates as possible", while admitting that "Some amount of logic is required" ([Jinja FAQ](https://jinja.palletsprojects.com/en/stable/faq/)). In this lab that means the facts about each router live in the variable files, and the template only arranges them.

<details class="deeper"><summary>Going deeper: whitespace, filters and tests in Jinja2</summary>

**Whitespace.** A `{% for %}` line would leave an empty line in the output. Ansible's `template`
module turns on Jinja2's `trim_blocks` by default, which removes the newline after a block tag, so
the loop in `frr.conf.j2` produces no blank lines. A `-` inside a tag trims whitespace by hand:
`{%- if x %}` removes the whitespace before the tag, `{{ x -}}` the whitespace after it. In
configuration where indentation means something (FRR's one-space sub-commands, YAML), check the
rendered file, not the template.

**Filters** transform a value, and chain left to right:

| Filter | Example | Result |
|---|---|---|
| `default` | `{{ mtu \| default(1500) }}` | `1500` when `mtu` isn't set |
| `mandatory` | `{{ asn \| mandatory }}` | stops the run with a clear error when `asn` is missing |
| `join` | `{{ [65001, 65002] \| join(' ') }}` | `65001 65002` |
| `regex_replace` | `{{ 'eth2' \| regex_replace('eth', 'ethernet-1/') }}` | `ethernet-1/2` |
| `to_nice_yaml` | `{{ interfaces \| to_nice_yaml }}` | the list printed as YAML |

Network teams also use the `ansible.utils.ipaddr` filters (for example, the network address of a
prefix, or the next host), which need the `ansible.utils` collection and Python's `netaddr`; they
aren't installed here.

**Tests and conditions.** `{% if intf.shutdown is defined and intf.shutdown %}` adds a block only
for some interfaces. `is defined`, `is none`, `is string` and comparisons are Jinja2 **tests**. Keep
logic in templates small: when a template grows many `if`s, the data model may be missing a
field.

</details>

### Playbooks, plays, tasks

A **playbook** is a YAML list of **plays**. A play says which hosts (`hosts: routers`) and lists **tasks** in order; each task calls one module with arguments. Ansible runs task 1 on every host (five in parallel), then task 2 on every host, and so on. A host where a task fails is dropped from the rest of the play; the others carry on.

The **`template` module** renders a Jinja2 file *on the controller* (where the variables are) and copies the result to the host, writing it only if the content differs. `delegate_to: localhost` runs a task on `controller` instead of the host, while keeping the host's variables. That is how this lab renders all three configurations into a local `build/` folder first.

### Applying a file to FRR: `frr-reload.py`

FRR reads `/etc/frr/frr.conf` only when it starts. Restarting FRR to apply a new file would drop every routing session for a moment.

FRR ships `frr-reload.py` instead. With `--reload <file>` it reads the file and `show running-config`. It works out the **lines to delete** and the **lines to add** to turn one into the other. Then it sends just those through `vtysh`, FRR's shell. With `--test <file>` it prints that difference and changes nothing (lab 3 uses this). Before it changes anything, it has `vtysh` parse the whole file, and refuses it all if one line is wrong.

Why is one file applied through a shell at all? FRR is built as a suite of separate programs: one daemon per routing protocol, plus a middleman daemon, zebra, that coordinates their routing decisions and talks to the data plane. A single shell, vtysh, talks to all of them. FRR's documentation gives the reason for the split: an error, crash or exploit in one protocol's daemon generally leaves the others running ([FRR: About](https://docs.frrouting.org/en/latest/about.html)). The shell is what lets one file, and one diff, cover every daemon.

<details class="deeper"><summary>Going deeper: how frr-reload.py works out what to change</summary>

`frr-reload.py` treats both the file and `show running-config` as a tree of **contexts**: a
top-level line such as `interface eth2` or `router bgp 65001` opens a context, and the indented
lines under it belong to it. Its steps:

1. **Read both sides through vtysh.** It runs the file, and the output of `show running-config`,
   through `vtysh`'s mark mode (`vtysh -m -f`), which parses every line and marks where each
   context ends. If `vtysh` can't parse the file, the script stops before changing anything.
2. **Normalize.** FRR prints some commands differently from how you may type them. The script
   carries its own rewrite rules for those cases so the same command compares equal.
3. **Diff per context.** For each context it lists lines present only in running (to delete, by
   sending `no <line>`) and lines present only in the file (to add). A context that exists only in
   running is marked for removal as well.
4. **Apply.** It sends the deletions and additions through `vtysh` and logs what it did to
   `/var/log/frr/frr-reload.log`.

`--test` stops after step 3 and prints the two lists, so you can review a change before it lands.
Some FRR commands have no clean `no` form or are order-sensitive (Border Gateway Protocol (BGP)
neighbor and peer-group lines are the usual examples), and the script carries special cases for them. When it gets one
wrong, the log shows which line failed.

</details>

Here Ansible puts the rendered file at `/etc/frr/intended/frr.conf`, a folder the `netops` account owns, and runs `frr-reload.py --reload` on it. `netops` belongs to FRR's `frr` and `frrvty` groups, so it can do this without root.

## Part 1 — Rendering configuration from data

### One template, three routers

Start with the data. On `controller`, in `/root/iac/ansible`, create the group and host variable files:

```yaml
# group_vars/routers.yml
# Every host in the routers group gets these, unless its own host_vars file overrides them.
log_level: informational
frr_intended: /etc/frr/intended/frr.conf
```

```yaml
# host_vars/r1.yml
loopback: 10.255.0.1
interfaces:
  - {name: eth2, peer: r2, address: 10.0.1.0/31}
  - {name: eth3, peer: r3, address: 10.0.3.0/31}
```

```yaml
# host_vars/r2.yml
loopback: 10.255.0.2
interfaces:
  - {name: eth2, peer: r1, address: 10.0.1.1/31}
  - {name: eth3, peer: r3, address: 10.0.2.0/31}
```

```yaml
# host_vars/r3.yml
loopback: 10.255.0.3
interfaces:
  - {name: eth2, peer: r2, address: 10.0.2.1/31}
  - {name: eth3, peer: r1, address: 10.0.3.1/31}
```

Then the structure, `templates/frr.conf.j2`. In FRR's configuration, a line starting with `!` is a comment:

```jinja
! {{ ansible_managed }}
frr defaults traditional
hostname {{ inventory_hostname }}
log syslog {{ log_level }}
service integrated-vtysh-config
!
{% for intf in interfaces %}
interface {{ intf.name }}
 description to-{{ intf.peer }}
 ip address {{ intf.address }}
exit
!
{% endfor %}
interface lo
 ip address {{ loopback }}/32
exit
!
```

```mermaid
flowchart LR
  INV["inventory.yml<br/>r1, r2, r3"] --> LOOP{"for each router"}
  LOOP --> MERGE["merge variables<br/>group_vars + host_vars"]
  MERGE --> J2["fill in<br/>frr.conf.j2"]
  J2 --> OUT["build/r1.conf<br/>on controller"]
```

Nothing leaves `controller` in this Part: `delegate_to: localhost` makes the `template` task write to `controller`'s own `build/` folder.

```show
title: How r3's variables merge before rendering
text: "This happens inside Ansible on controller. Step through the merge for r3; later sources win. The values are what ansible-inventory --host r3 prints."
simplifies: "The facts in the cache from lab 1 are left out; the interfaces list is shown one item per row."
scene:
  type: table
  from: "auto-iac-templates run: ansible-inventory --host r3 (ansible-core 2.17.0)"
tables:
  "r3: variables":
    columns: [name, value, from]
    rows:
      - [ansible_host, 192.168.0.3, inventory.yml]
simulate:
  - caption: "inventory.yml gives r3 the address Ansible connects to."
    mark: {"r3: variables": {ansible_host: info}}
  - caption: "group_vars/routers.yml applies to every host in the routers group, r3 included."
    tables:
      "r3: variables":
        set:
          - [log_level, informational, group_vars/routers.yml]
          - [frr_intended, /etc/frr/intended/frr.conf, group_vars/routers.yml]
  - caption: "host_vars/r3.yml adds r3's own values: its loopback and its two links."
    tables:
      "r3: variables":
        set:
          - [loopback, 10.255.0.3, host_vars/r3.yml]
          - ["interfaces[0]", "eth2, peer r2, 10.0.2.1/31", host_vars/r3.yml]
          - ["interfaces[1]", "eth3, peer r1, 10.0.3.1/31", host_vars/r3.yml]
  - caption: "What if host_vars/r3.yml also set log_level: debugging? ansible-inventory then shows debugging for r3: host_vars comes later in the precedence order."
    tables:
      "r3: variables":
        set:
          - [log_level, debugging, host_vars/r3.yml]
    mark: {"r3: variables": {log_level: warn}}
  - caption: "The template engine, Jinja2, fills frr.conf.j2 with this one merged set and writes build/r3.conf on controller. No packet leaves controller."
```

**Predict.** The card showed a host's own `log_level` winning for `r3`. Now turn it around. If `group_vars/routers.yml` said `debugging` and only `host_vars/r3.yml` said `informational`, which routers would log at the debugging level?

**Task 1.** Write the files above and this playbook, `render.yml`, then render all three configurations into `build/` and read `r1`'s:

```yaml
- name: Render every router's FRR configuration on the controller
  hosts: routers
  gather_facts: false
  tasks:
    - name: Render templates/frr.conf.j2 into build/<router>.conf
      ansible.builtin.template:
        src: templates/frr.conf.j2
        dest: "build/{{ inventory_hostname }}.conf"
      delegate_to: localhost
```

```bash on:controller
cd /root/iac/ansible
mkdir -p build
ansible-playbook render.yml
cat build/r1.conf
```

```text
PLAY [Render every router's FRR configuration on the controller] ***************

TASK [Render templates/frr.conf.j2 into build/<router>.conf] *******************
changed: [r1 -> localhost]
changed: [r2 -> localhost]
changed: [r3 -> localhost]

PLAY RECAP *********************************************************************
r1                         : ok=1    changed=1    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
r2                         : ok=1    changed=1    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
r3                         : ok=1    changed=1    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0

! Ansible managed
frr defaults traditional
hostname r1
log syslog informational
service integrated-vtysh-config
!
interface eth2
 description to-r2
 ip address 10.0.1.0/31
exit
!
interface eth3
 description to-r3
 ip address 10.0.3.0/31
exit
!
interface lo
 ip address 10.255.0.1/32
exit
!
```

Read the output. `r1 -> localhost` says the task ran for host `r1` but on `controller`. The `PLAY RECAP` is the summary to read first after every run. Per host, it counts the tasks that were `ok` and the tasks that `changed` something, and says whether the host was `unreachable` or `failed`.

Run `ansible-playbook render.yml` a second time: every host now shows `changed=0`, because the files already have exactly that content.

### What if a host overrides a group value?

Add `log_level: debugging` to `host_vars/r3.yml` and render only `r3`, with `--diff` to see what would change in the file:

```bash on:controller
echo 'log_level: debugging' >> host_vars/r3.yml
ansible-playbook render.yml --diff -l r3
```

```text
TASK [Render templates/frr.conf.j2 into build/<router>.conf] *******************
--- before: build/r3.conf
+++ after: /root/.ansible/tmp/ansible-local-516yhz6_cnt/tmpkp0ujoju/frr.conf.j2
@@ -1,7 +1,7 @@
 ! Ansible managed
 frr defaults traditional
 hostname r3
-log syslog informational
+log syslog debugging
 service integrated-vtysh-config
 !
 interface eth2

changed: [r3 -> localhost]
```

Now remove that line again (`sed -i '/^log_level: debugging/d' host_vars/r3.yml`) and render `r3` once more. And misspell a variable to see that Ansible refuses to guess:

```bash on:controller
ansible r1 -m debug -a "msg={{ loopbak }}"
```

```text
r1 | FAILED! => {
    "msg": "The task includes an option with an undefined variable. The error was: 'loopbak' is undefined. 'loopbak' is undefined"
}
```

### What happened

For each host, Ansible built one merged set of variables (`group_vars/routers.yml`, then `host_vars/<host>.yml` on top), and Jinja2 filled the template from it. `r3`'s own `log_level` beat the group's because `host_vars` comes later in the precedence order. `r1` and `r2` were untouched. `-l r3` limits the run, but even without it their files would not change.

`--diff` showed the change as a unified diff before you looked at the file: you will use that on real routers in lab 3. Nothing has touched a router yet: rendering first and reading the result is how you catch a template mistake before it costs anything.

> **Think about it:** the template turns `peer: r2` into `description to-r2`. If someone recables `eth2` to a different router, the description is wrong until someone edits the data. Where should the truth about cabling come from?

```quiz
question: "group_vars/routers.yml sets log_level informational and host_vars/r3.yml sets log_level debugging. What does r3's rendered file get?"
choices:
  - text: "debugging, because host_vars is applied on top of group_vars"
    correct: true
    why: "A host's own variables beat its group's in Ansible's precedence order."
  - text: "informational, because the group is more general"
    why: "More general means lower precedence; the host's own value wins."
  - text: "Both lines, one after the other"
    why: "Variables merge into one value per name before Jinja2 renders anything."
```

```quiz
question: "Why render every configuration into build/ before pushing anything?"
choices:
  - text: "You can read the result, and see a diff, before a template mistake reaches a router"
    correct: true
    why: "Rendering touches no device, so it is a safe place to catch errors."
  - text: "Routers can only load configuration from a build folder"
    why: "The push in Part 2 copies files over Secure Shell (SSH); build/ is for review."
  - text: "Rendering on the router is slower"
    why: "Speed isn't the reason; review is."
```

## Part 2 — Pushing and applying the configuration

### From a file on the controller to running configuration

Rendering is half the job; the routers still run nothing. The playbook for real work, `site.yml`, does two things on each router: put the rendered file in `/etc/frr/intended/`, and have FRR apply it.

```mermaid
sequenceDiagram
  participant C as controller
  participant R as r2
  C->>C: render frr.conf.j2 with r2's variables
  C->>R: copy to /etc/frr/intended/frr.conf (only if different)
  C->>R: frr-reload.py --reload /etc/frr/intended/frr.conf
  R->>R: diff file vs show running-config
  R->>R: vtysh applies only the added and deleted lines
```

```show
title: Pushing a configuration over SSH
text: "Live: SSH on Transmission Control Protocol (TCP) port 22, on controller's management port while site.yml runs: one session per router, two tasks each."
live:
  link: controller:eth1
  filter: tcp port 22
  label: "SSH (Ansible)"
  color: "#1c7ed6"
simulate:
  - caption: "Task 1 of the play: the template module copies each router's rendered file, only if it differs."
    send:
      - {path: [controller, sw1, r1], label: "copy frr.conf", color: "#1c7ed6"}
      - {path: [controller, sw1, r2], label: "copy frr.conf", color: "#1c7ed6"}
      - {path: [controller, sw1, r3], label: "copy frr.conf", color: "#1c7ed6"}
  - caption: "Task 2: frr-reload.py on each router turns the difference into vtysh commands."
    send:
      - {path: [controller, sw1, r1], label: "frr-reload.py --reload", color: "#2b8a3e"}
      - {path: [controller, sw1, r2], label: "frr-reload.py --reload", color: "#2b8a3e"}
      - {path: [controller, sw1, r3], label: "frr-reload.py --reload", color: "#2b8a3e"}
```

```show
title: The first run of site.yml, task by task
text: "Task 2's first run as a grid: one row per router, one column per task."
simplifies: "The two tasks and the recap; the per-host order and the SSH sessions are left out."
scene:
  type: lanes
  from: "auto-iac-templates, first ansible-playbook site.yml run (output below)"
  lanes: [r1, r2, r3]
  slots: [{tmpl: template task}, {reload: frr-reload.py task}, {recap: "summary (PLAY RECAP)"}]
simulate:
  - caption: "First run: each router has no file yet, so the template task copies one and says changed."
    pins: {now: tmpl}
    mark: {r1.tmpl: {text: changed, tone: warn}, r2.tmpl: {text: changed, tone: warn}, r3.tmpl: {text: changed, tone: warn}}
  - caption: "frr-reload.py applies the new lines to each router's running configuration: changed."
    pins: {now: reload}
    mark: {r1.reload: {text: changed, tone: warn}, r2.reload: {text: changed, tone: warn}, r3.reload: {text: changed, tone: warn}}
  - caption: "The summary (PLAY RECAP): two tasks ok, both changed, on every router."
    pins: {now: recap}
    mark: {r1.recap: {text: ok=2 changed=2, tone: warn}, r2.recap: {text: ok=2 changed=2, tone: warn}, r3.recap: {text: ok=2 changed=2, tone: warn}}
```

**Predict.** `site.yml` has two tasks. After the first run, everything is applied. What will the `PLAY RECAP` say about `changed` when you run it a second time, with nothing different?

**Task 2.** Write `site.yml` and run it, then look at `r2`:

```yaml
- name: Configure the routers from their variables
  hosts: routers
  gather_facts: false
  tasks:
    - name: Put the rendered configuration on the router
      ansible.builtin.template:
        src: templates/frr.conf.j2
        dest: "{{ frr_intended }}"
        mode: "0640"

    - name: Make FRR's running configuration match the file
      ansible.builtin.command: /usr/lib/frr/frr-reload.py --reload {{ frr_intended }}
```

```bash on:controller
ansible-playbook site.yml
```

```text
PLAY [Configure the routers from their variables] ******************************

TASK [Put the rendered configuration on the router] ****************************
changed: [r3]
changed: [r2]
changed: [r1]

TASK [Make FRR's running configuration match the file] *************************
changed: [r2]
changed: [r3]
changed: [r1]

PLAY RECAP *********************************************************************
r1                         : ok=2    changed=2    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
r2                         : ok=2    changed=2    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
r3                         : ok=2    changed=2    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

```on:r2
show running-config
show interface brief
```

```vendors
junos:
  cmd: |
    show interfaces terse
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-interfaces-terse.html
```

```text
Current configuration:
!
frr version 10.4.1_git
frr defaults traditional
hostname r2
log syslog informational
service integrated-vtysh-config
!
interface eth2
 description to-r1
 ip address 10.0.1.1/31
exit
!
interface eth3
 description to-r3
 ip address 10.0.2.0/31
exit
!
interface lo
 ip address 10.255.0.2/32
exit
!
end
Interface       Status  VRF             Addresses
---------       ------  ---             ---------
eth0            up      default         172.20.20.17/24
                                        + 3fff:172:20:20::11/64
eth1            up      default         192.168.0.2/24
                                        fe80::a8c1:abff:fef1:897b/64
eth2            up      default         10.0.1.1/31
                                        fe80::a8c1:abff:fe17:6636/64
eth3            up      default         10.0.2.0/31
                                        fe80::a8c1:abff:fe3c:22f9/64
lo              up      default         10.255.0.2/32
```

Now ping across both of `r2`'s links, and one loopback (or run **Ping across the fabric links from r2** from **Tests**):

```bash on:r2
ping -c2 -W1 10.0.1.0 | tail -2
ping -c2 -W1 10.0.2.1 | tail -2
ping -c1 -W1 10.255.0.1
```

```text
2 packets transmitted, 2 received, 0% packet loss, time 1063ms
rtt min/avg/max/mdev = 0.035/0.060/0.085/0.025 ms
2 packets transmitted, 2 received, 0% packet loss, time 1024ms
rtt min/avg/max/mdev = 0.032/0.078/0.125/0.046 ms
ping: connect: Network unreachable
```

Run `ansible-playbook site.yml` once more and read only the recap:

```text
PLAY RECAP *********************************************************************
r1                         : ok=2    changed=1    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
r2                         : ok=2    changed=1    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
r3                         : ok=2    changed=1    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

### What happened

The `template` task copied each router's file and reported `changed`. Then `frr-reload.py` compared the file with the empty running configuration and added the interface lines through `vtysh`. FRR's `zebra` daemon put the addresses on the Linux interfaces.

`show running-config` now matches the file line for line, plus `frr version`, which FRR adds itself. The directly connected neighbors answer, but `10.255.0.1` doesn't: `r2` has no route to it, because no routing protocol runs yet (lab 4 adds one).

The second run shows `changed=1` per router although nothing changed. The template task saw identical content and said `ok`; the `command` task ran `frr-reload.py` again and, as in lab 1, Ansible counts any command as a change. A playbook that always reports a change hides the runs that really changed something. That is the next lab.

```quiz
question: "On a second run with nothing different, why does the PLAY RECAP still show changed=1 per router?"
choices:
  - text: "The command task running frr-reload.py always counts as changed"
    correct: true
    why: "Ansible can't tell what a command did, so it reports every command as a change; the template task said ok."
  - text: "The template task rewrote the same file"
    why: "The template task compared contents and reported ok."
  - text: "FRR's running configuration really changed"
    why: "Nothing changed on the router; the recap is misleading, which lab 3 fixes."
```

```quiz
question: "After Task 2, r2 answers its directly connected neighbors but not 10.255.0.1. Why?"
choices:
  - text: "No routing protocol runs yet, so r2 has no route to r1's loopback"
    correct: true
    why: "The playbook added interface addresses only; routing comes in lab 4."
  - text: "frr-reload.py failed on r1"
    why: "The connected neighbors answer, so the addresses were applied."
  - text: "The management network blocks fabric traffic"
    why: "The fabric links don't use the management network at all."
```

## Implementation notes

- **Why `/etc/frr/intended/` and not `/etc/frr/frr.conf`.** In PYITE, `frr.conf` is the lab's startup file, bound into the container, and FRR's own `write memory` owns it. Keeping Ansible's copy in its own file makes it clear which file is the intent, and lets `netops` own it without owning FRR's.
- **`frr-reload.py` needs write access** to `/var/log/frr` (its log) and `/var/run/frr` (scratch files). The routers' start script gives FRR's `frr` group write access to both, and `netops` is in that group.
- **`ansible_managed`** is the plain string `Ansible managed` in `ansible-core` 2.17; it can be set in `ansible.cfg` to include the template's name.

## Summary

- A configuration mixes structure, which is the same on every router, with values, which differ. A template holds the structure once, and variable files hold the values.
- Ansible merges variables from many places in a fixed order of precedence. A host variable wins over a group variable, and an extra variable on the command line always wins.
- An undefined variable stops the run instead of producing a half-written configuration.
- The template module renders on the controller, where the variables are, and copies the result to the host only if the content differs.
- You rendered all three configurations into a local folder first. Reading the result there catches a template mistake before it touches a router.
- FRR's reload script compares a file with the running configuration and sends only the lines that differ, so no restart is needed. It refuses the whole file if one line is wrong.
- After your first real run, r2's direct neighbors answer but r1's loopback doesn't, because no routing protocol runs yet.
- A second run still reports one change per router: Ansible counts any command as a change. The next lab fixes that.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Variable | a name with a value, available to templates and tasks | Variables and where they come from |
| Precedence | the fixed order that decides which place wins when two set the same name | Variables and where they come from |
| Group variables | values in a file named after a group; they apply to every host in it | Variables and where they come from |
| Host variables | values for one host; they win over the group's | Variables and where they come from |
| Template | a text file with placeholders that Jinja2 fills in | Jinja2 templates |
| Magic variable | a variable Ansible sets itself and overrides if you try to set it, such as the host's name in the inventory | Jinja2 templates |
| Playbook | a YAML list of plays | Playbooks, plays, tasks |
| Play | says which hosts, and lists tasks in order | Playbooks, plays, tasks |
| Task | one call of a module with arguments | Playbooks, plays, tasks |
| Render | to turn data and a template into a finished configuration file | Part 1 — Rendering configuration from data |
| Play recap | the summary per host at the end of a run | One template, three routers |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check auto-iac-templates
```

## Security lens

- A template can produce anything the data allows. Someone who can edit `host_vars/` can reconfigure a router without touching it, so the variable files need the same review as the routers.
- Notice it: every router's `/etc/frr/intended/frr.conf` starts with `! Ansible managed`; a running configuration that differs from that file is a hand edit or an attack (lab 3 detects this).
- Stop it: keep the project in git with required review, and run playbooks from one controlled place, never from laptops.

## Further consideration

1. This lab copies whole configuration files. Some teams template only fragments (one per feature) and assemble them. What does each approach make easier, and which makes drift harder to hide?
2. The `/31` addresses are written twice, once at each end of a link. What could go wrong, and how would you derive one end from the other? (Lab 4.)
3. `frr-reload.py` applies the difference, not the file. Can a difference be applied in an order that briefly breaks something, such as removing an address before adding its replacement?
4. Why might a team still restart a daemon from the full file in some cases, accepting the outage?

## Reference

- [Ansible: Using variables, variable precedence](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_variables.html#understanding-variable-precedence): the precedence order (Concepts, Part 1).
- [Ansible: Special Variables](https://docs.ansible.com/ansible/latest/reference_appendices/special_variables.html): magic variables "cannot be set directly by the user"; the name of the current host in the inventory (Concepts, Part 1).
- [Ansible: Templating (Jinja2)](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_templating.html): templates, filters, undefined variables (Concepts, Part 1).
- [Ansible `template` module](https://docs.ansible.com/ansible/latest/collections/ansible/builtin/template_module.html): render and copy, `--diff` (Tasks 1 and 2); `trim_blocks` defaults to true (Going deeper).
- [Ansible: Controlling where tasks run (`delegate_to`)](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_delegation.html): rendering on the controller (Task 1).
- [FRR: Basic setup, frr-reload](https://docs.frrouting.org/en/latest/setup.html): applying a configuration file to running FRR without a restart (Concepts, Part 2).
- [FRR `tools/frr-reload.py.in`](https://github.com/FRRouting/frr/blob/master/tools/frr-reload.py.in): `vtysh -m -f` for the file and `show running-config`, "Lines To Delete" / "Lines To Add", `--test`, default log `/var/log/frr/frr-reload.log` (Going deeper).
- [Jinja2 template designer documentation](https://jinja.palletsprojects.com/en/stable/templates/): `{{ }}`, `{% for %}`, filters (Concepts).
- [Jinja2 release history](https://pypi.org/project/Jinja2/#history), Python Package Index (PyPI): version 2.0 released July 17, 2008 (Introduction).
- [Jinja: Template Designer Documentation](https://jinja.palletsprojects.com/en/stable/templates/), synopsis: syntax "heavily inspired by Django and Python" (Introduction).
- [Jinja FAQ](https://jinja.palletsprojects.com/en/stable/faq/): the name, a Shinto shrine and "temple and template"; "remove as much logic from templates as possible" (Introduction; Concepts, Jinja2).
- [FRR: About](https://docs.frrouting.org/en/latest/about.html): a suite of daemons, zebra as the middleman, vtysh as one shell, and the resiliency reason for separate processes (Concepts, applying a file to FRR).
- Packet Pushers, ["Free Range Routing Project Forks Quagga"](https://packetpushers.net/free-range-routing-project-forks-quagga/), April 10, 2017: Cumulus Networks, 6WIND and BigSwitch Networks; the pace of development; a backlog of 3,000 patches (Introduction).
