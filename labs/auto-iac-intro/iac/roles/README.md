# Roles and a source of truth for the fabric

## Introduction

**Where this lab starts.** The reading `auto-iac-primer` tells this module's story: a description of how the
network should end up, which tools apply again and again. `auto-iac-idempotence` made the playbook honest: it
reports only real changes, and it finds a router someone edited by hand. This lab is about where the
description itself lives.

**The problem this lab solves.** The data is spread over one file per router, and every link is written
twice, once at each end. Sooner or later the two ends disagree, and adding a router means editing several
files. The fix is a **source of truth**: one place where each fact about the intended network is written
once, and every tool and every person reads it. The logic that turns it into configuration is packaged as a
**role**, Ansible's unit of reuse.

**Where the idea came from.** Big networks keep their source of truth in a database. One of them, NetBox, was
developed by Jeremy Stretch while he was a network engineer at DigitalOcean in 2015, and DigitalOcean released
it as open source in June 2016 ([NetBox: Introduction](https://netboxlabs.com/docs/netbox/introduction/)).
This lab keeps the same idea in one small file, in git.

**The routing this lab rolls out.** With the source of truth in place, one line of data turns on Open
Shortest Path First (OSPF) on every router. OSPF Version 2 is specified in Request for Comments (RFC) 2328,
written by J. Moy of Ascend Communications and published in April 1998. It says the protocol "was developed
by the OSPF working group of the Internet Engineering Task Force" ([RFC 2328 §1](https://www.rfc-editor.org/rfc/rfc2328.html#section-1)).
"OSPF in one paragraph" under Concepts sums up what this lab needs from it.

**Where this lab fits.** It is the fourth of the seven labs of the `auto-iac` series, in the module "Ansible
and OpenTofu, first steps". It follows `auto-iac-idempotence`. `auto-iac-tofu-basics` comes next and brings in
OpenTofu, and in `auto-iac-pipeline` the same source of truth feeds both tools.

## Before you start

- `auto-iac-idempotence`: `site.yml` with a reload handler and a drift check.
- `ospf-adjacencies-hellos`: OSPF neighbors and the `Full` state, if you want the protocol side in depth. The Concepts section sums up what this lab needs.

You also need to read a routing table entry: its next hops, its administrative distance and its metric.

## Scenario

The playbook works, but its data is spread over three `host_vars` files, and every link is written twice, once at each end. Add a fourth router and you edit four files and hope the two ends of each link agree. In this lab you work in four steps:

1. Move the whole fabric into one file that lists each router and each link once.
2. Package the logic as an Ansible **role**.
3. Prove the refactor changes nothing.
4. Roll out an OSPF underlay (in this lab, the routing that lets the routers reach each other's loopbacks) to all three routers by adding one line of data.

| Link | Subnet | A end | B end | OSPF cost |
|---|---|---|---|---|
| `r1–r2` | `10.0.1.0/31` | `r1 eth2` `.0` | `r2 eth2` `.1` | 10 |
| `r2–r3` | `10.0.2.0/31` | `r2 eth3` `.0` | `r3 eth2` `.1` | 10 |
| `r1–r3` | `10.0.3.0/31` | `r1 eth3` `.0` | `r3 eth3` `.1` | 10 |

| Router | Loopback and OSPF router ID | Management |
|---|---|---|
| `r1` | `10.255.0.1/32` | `192.168.0.1` |
| `r2` | `10.255.0.2/32` | `192.168.0.2` |
| `r3` | `10.255.0.3/32` | `192.168.0.3` |

## Concepts for this lab

### A source of truth

A **source of truth** is the one place where the intended state of the network is written down, so every tool and every person reads the same answer. Big networks keep it in a database such as NetBox or Nautobot; a small one can keep it in a YAML Ain't Markup Language (YAML) file in git. What matters is that each fact appears **once**. A `/31` link has two ends; if both are typed by hand, sooner or later one end says `10.0.2.0/31` and the other `10.0.3.1/31`. Write the link once, and derive both ends from it.

```yaml
links:
  - {a: {node: r1, port: eth2, ip: 10.0.1.0}, b: {node: r2, port: eth2, ip: 10.0.1.1}, prefix: 31, cost: 10}
```

From that one line, `r1` gets `interface eth2`, `description to-r2`, `ip address 10.0.1.0/31`, and `r2` gets the mirror image. A property of the link, such as its OSPF cost, is stored once too, so both ends always agree. OSPF does work with different costs at each end. But traffic can then take different paths in each direction, and storing the cost once rules that out.

The same file will feed OpenTofu in lab 7, which is the real payoff: two tools, one truth.

What belongs in a source of truth is the *intended* network, not a copy of what the routers report. NetBox, one of the databases named above, says so in its own introduction: it "intends to represent the desired state of a network versus its operational state", and "automated import of live network state is strongly discouraged" ([NetBox: Introduction](https://netboxlabs.com/docs/netbox/introduction/)).

For this series the consequence is concrete: if the record were filled from the routers, a wrong hand edit would become the new truth, and the drift check of lab 3 would have nothing to compare the routers against.

### Roles

A **role** is Ansible's unit of reuse: a folder with a fixed layout that bundles everything for one job, so a playbook can just say "apply the `frr` role":

```text
roles/frr/
  tasks/main.yml        what to do (render, check for drift)
  handlers/main.yml     reload frr
  templates/frr.conf.j2 the template, found without a path
  defaults/main.yml     default variables, lowest precedence of all
```

Roles are how teams share automation; Ansible Galaxy describes itself as "a free site for finding, downloading, and sharing community developed collections and roles" ([Ansible Galaxy user guide](https://docs.ansible.com/ansible/latest/galaxy/user_guide.html)). They are also how one playbook configures different device types: `roles: [frr]` for FRRouting (FRR) routers, another role for switches. Variables in `defaults/` are meant to be overridden: here the role defaults `log_level` to `warnings`, and `group_vars/routers.yml` sets `informational`, which wins.

`vars_files` in a play loads extra variable files for that play. Loading `../fabric.yml` makes one variable, `fabric`, available to every router, and each router picks out its own part with `inventory_hostname`.

### Picking out one router's links in Jinja2

The template walks every link, and for each link looks at both ends, keeping only the end that belongs to this router:

```jinja
{% for link in fabric.links %}
{% for end, peer in [(link.a, link.b), (link.b, link.a)] if end.node == inventory_hostname %}
interface {{ end.port }}
 description to-{{ peer.node }}
 ip address {{ end.ip }}/{{ link.prefix }}
exit
{% endfor %}
{% endfor %}
```

The inner loop iterates over the pair `(a, b)` and `(b, a)` with a filter (`if end.node == …`). So `end` is always this router's side, and `peer` the far side.

### A safe refactor changes nothing

Refactoring means changing how the code is organized without changing what it produces. With infrastructure as code, you can test that. If the refactor is right, the rendered files are identical. The `template` task then says `ok` on every router, and the drift check finds nothing. A `changed` in that run is a bug in the refactor, caught before it touched the network.

### OSPF in one paragraph

OSPF is a link-state routing protocol. Each router floods a description of its links, so every router builds the same map. Each one then computes shortest paths from that map; a path's cost is the sum of its link costs. Two routers on a link become neighbors after exchanging Hello packets. They reach the `Full` state when their maps are synchronized. On a point-to-point link (`ip ospf network point-to-point`) no designated router (on a shared network, the router that advertises the network itself; Request for Comments (RFC) 2328 §1.2) is elected, so `Full` comes quickly. A **passive** interface (`ip ospf passive`) is advertised but sends no Hellos, which is right for a loopback.

OSPF Version 2, the one in this lab, is specified in RFC 2328. The RFC says that its link-state design, for the Transmission Control Protocol and Internet Protocol (TCP/IP) suite, "is a departure from the Bellman-Ford base used by traditional TCP/IP internet routing protocols", and states its goal: "much work has been done to produce a protocol that responds quickly to topology changes, yet involves small amounts of routing protocol traffic" ([RFC 2328 §1](https://www.rfc-editor.org/rfc/rfc2328.html#section-1)).

Section 1.1 adds that every router holds "an identical database" and distributes its own part of it "by flooding". For this lab that means a cost typed once in the source of truth, and rendered into each router's file, ends up in every router's map, and so in every router's choice of path.

<details class="deeper"><summary>Going deeper: what the OSPF lines in the template turn on</summary>

**Hellos.** Every 10 seconds (the `HelloInterval`) each router sends an OSPF Hello to the multicast
address `224.0.0.5` on each OSPF interface, as Internet Protocol (IP) protocol number 89. Two routers become neighbors only if
their Hellos agree on the area ID, the Hello and Dead intervals (default 10 and 40 seconds, Request for
Comments (RFC) 2328 Appendix C.3), the authentication type and some option bits; on broadcast networks, the
subnet mask too. Each Hello lists the neighbors the sender has heard, which is how a router knows
the link works both ways.

**Neighbor states** (RFC 2328 §10.1), as `show ip ospf neighbor` prints them:

| State | What has happened |
|---|---|
| `Down` | no Hello heard within the Dead interval |
| `Init` | a Hello arrived, but it doesn't list me yet |
| `2-Way` | my router ID is in its Hello: two-way communication |
| `ExStart` / `Exchange` | the two agree who leads, then swap summaries of their link-state databases |
| `Loading` | each requests the link-state advertisements (LSAs) it is missing |
| `Full` | both databases match; the adjacency carries routing |

On a broadcast segment, routers other than the designated router (DR) and backup designated router (BDR) stop at
`2-Way` with each other, which is normal. `ip ospf network point-to-point` removes the DR election
altogether, which is why the lab shows `Full/-`.

**From database to routes.** Each router originates one **router-LSA** (type 1) listing its links
and their costs: here two point-to-point links at cost 10, a stub link for each link's subnet
(RFC 2328 §12.4.1.1 adds one for every numbered point-to-point interface) and a stub link for its
loopback. The
LSAs are flooded to every router in the area, each router runs Dijkstra's shortest-path-first
(SPF) algorithm with itself as the root, and installs the results with administrative distance
110 in FRR. `ip ospf passive` keeps the loopback in the router-LSA but sends no Hellos on it.

</details>

## Part 1 — One source of truth, packaged as a role

### Moving the data, not the result

Write the source of truth at `/root/iac/fabric.yml`, one level above the Ansible project, because OpenTofu will read it too:

```yaml
fabric:
  domain: lab.example
  routers:
    r1: {loopback: 10.255.0.1, mgmt: 192.168.0.1}
    r2: {loopback: 10.255.0.2, mgmt: 192.168.0.2}
    r3: {loopback: 10.255.0.3, mgmt: 192.168.0.3}
  links:              # each link once; both ends are derived from it
    - {a: {node: r1, port: eth2, ip: 10.0.1.0}, b: {node: r2, port: eth2, ip: 10.0.1.1}, prefix: 31, cost: 10}
    - {a: {node: r2, port: eth3, ip: 10.0.2.0}, b: {node: r3, port: eth2, ip: 10.0.2.1}, prefix: 31, cost: 10}
    - {a: {node: r1, port: eth3, ip: 10.0.3.0}, b: {node: r3, port: eth3, ip: 10.0.3.1}, prefix: 31, cost: 10}
```

```mermaid
flowchart LR
  F["fabric.yml<br/>3 routers, 3 links"] --> P["site.yml<br/>vars_files + roles: [frr]"]
  P --> R1["r1: eth2, eth3, lo"]
  P --> R2["r2: eth2, eth3, lo"]
  P --> R3["r3: eth2, eth3, lo"]
```

```show
title: A refactor the network doesn't notice
text: "The role's files after Task 1, and the dry run that proves the refactor safe. Step through it."
simplifies: "Only the role's own files and the two the play reads; the check run's output is trimmed to the task results and the recap."
scene:
  - type: tree
    nodes:
      - {id: fabric, label: fabric.yml}
      - {id: ansible, label: ansible/}
      - {id: site, parent: ansible, label: site.yml}
      - {id: roles, parent: ansible, label: roles/}
      - {id: frr, parent: roles, label: frr/}
      - {id: defaults, parent: frr, label: defaults/}
      - {id: dm, parent: defaults, label: main.yml}
      - {id: handlers, parent: frr, label: handlers/}
      - {id: hm, parent: handlers, label: main.yml}
      - {id: tasks, parent: frr, label: tasks/}
      - {id: tm, parent: tasks, label: main.yml}
      - {id: templates, parent: frr, label: templates/}
      - {id: j2, parent: templates, label: frr.conf.j2}
  - {type: terminal, host: "root@controller: /root/iac/ansible", prompt: "#", from: "auto-iac-roles, check run after Task 1 (output below)"}
simulate:
  - caption: "site.yml loads ../fabric.yml with vars_files and lists one role, frr. Everything per router now comes from fabric.yml."
    mark: {site: {text: "roles: [frr]", tone: info}, fabric: {text: "3 routers, 3 links", tone: info}}
  - caption: "The role holds what lab 3 had loose: default values, the reload step (handler), the three tasks and the template, each in its fixed folder."
    mark: {dm: {text: "log_level: warnings", tone: muted}, hm: {text: reload frr, tone: info}, tm: {text: 3 tasks, tone: info}, j2: {text: walks fabric.links, tone: info}}
  - caption: "The dry run renders every router's file from fabric.yml. It is byte for byte the file already on the router: ok on all three."
    run:
      cmd: ansible-playbook site.yml --check --diff
      out: |
        TASK [frr : Put the rendered configuration on the router] ****
        ok: [r2]
        ok: [r1]
        ok: [r3]
      hl: {"frr : Put the rendered configuration": info}
  - caption: "The drift check finds running equal to the file on all three, so Show the drift is skipped."
    run:
      out: |
        TASK [frr : Look for drift between running and the file] ****
        ok: [r3]
        ok: [r2]
        ok: [r1]
        TASK [frr : Show the drift] ****
        skipping: [r1]
        skipping: [r2]
        skipping: [r3]
      hl: {"skipping: [r1]": muted}
  - caption: "The summary (PLAY RECAP): changed=0 on every router. The data moved and the tasks moved, and the network didn't notice."
    run:
      out: |
        PLAY RECAP ****
        r1  : ok=2    changed=0    unreachable=0    failed=0    skipped=1
        r2  : ok=2    changed=0    unreachable=0    failed=0    skipped=1
        r3  : ok=2    changed=0    unreachable=0    failed=0    skipped=1
      hl: {"changed=0": ok}
```

**Predict.** The card shows the refactor done right: `changed=0` everywhere. Suppose instead you mistyped one end's `ip` in `fabric.yml`. Which task would report `changed`, on which router, and how would `--check --diff` let you catch it before a real run?

**Task 1.** In `/root/iac/ansible`, create the role from the pieces you already have, point `site.yml` at it, and delete what it replaces:

```yaml
# roles/frr/defaults/main.yml
# Role defaults: the lowest precedence of all, so group_vars and host_vars override them.
log_level: warnings
frr_intended: /etc/frr/intended/frr.conf
```

```yaml
# roles/frr/tasks/main.yml: the tasks from lab 3, unchanged (a role's template needs no path)
- name: Put the rendered configuration on the router
  ansible.builtin.template:
    src: frr.conf.j2
    dest: "{{ frr_intended }}"
    mode: "0640"
  notify: reload frr

- name: Look for drift between running and the file
  ansible.builtin.command: /usr/lib/frr/frr-reload.py --test {{ frr_intended }}
  register: drift
  changed_when: drift.stdout | trim | length > 0
  check_mode: false
  notify: reload frr

- name: Show the drift
  ansible.builtin.debug:
    var: drift.stdout_lines
  when: drift is changed
```

```yaml
# roles/frr/handlers/main.yml
- name: reload frr
  ansible.builtin.command: /usr/lib/frr/frr-reload.py --reload {{ frr_intended }}
```

```jinja
! {{ ansible_managed }}
frr defaults traditional
hostname {{ inventory_hostname }}
log syslog {{ log_level }}
service integrated-vtysh-config
!
{% for link in fabric.links %}
{% for end, peer in [(link.a, link.b), (link.b, link.a)] if end.node == inventory_hostname %}
interface {{ end.port }}
 description to-{{ peer.node }}
 ip address {{ end.ip }}/{{ link.prefix }}
exit
!
{% endfor %}
{% endfor %}
interface lo
 ip address {{ fabric.routers[inventory_hostname].loopback }}/32
exit
!
```

That is `roles/frr/templates/frr.conf.j2`. Then `group_vars/routers.yml` keeps only `log_level: informational`, and `site.yml` becomes:

```yaml
- name: Configure the fabric from the source of truth
  hosts: routers
  gather_facts: false
  vars_files:
    - ../fabric.yml
  roles:
    - frr
```

```bash on:controller
cd /root/iac/ansible
rm -rf host_vars templates render.yml build
ansible-playbook site.yml --check --diff
```

```text
PLAY [Configure the fabric from the source of truth] ***************************

TASK [frr : Put the rendered configuration on the router] **********************
ok: [r2]
ok: [r1]
ok: [r3]

TASK [frr : Look for drift between running and the file] ***********************
ok: [r3]
ok: [r2]
ok: [r1]

TASK [frr : Show the drift] ****************************************************
skipping: [r1]
skipping: [r2]
skipping: [r3]

PLAY RECAP *********************************************************************
r1                         : ok=2    changed=0    unreachable=0    failed=0    skipped=1    rescued=0    ignored=0
r2                         : ok=2    changed=0    unreachable=0    failed=0    skipped=1    rescued=0    ignored=0
r3                         : ok=2    changed=0    unreachable=0    failed=0    skipped=1    rescued=0    ignored=0
```

Run it for real (`ansible-playbook site.yml`): the recap is the same, `changed=0` on every router.

### What happened

Task names now start with `frr :`, the role they came from. The `template` task rendered each router's configuration from `fabric.yml` instead of `host_vars`. It compared the result with the file on the router and found it byte-for-byte identical, so `ok`. The drift check found the running configuration matching too. Three files of per-router data became one file with each fact written once, and the network didn't notice: that is what a safe refactor looks like. `log_level` came out `informational`, because `group_vars` beats role defaults.

<details class="deeper"><summary>Going deeper: how the play finds the role, and what happens to its variables</summary>

`roles: [frr]` makes Ansible look for a folder named `frr` in `roles/` next to the playbook (then in
the paths set by `roles_path`). Inside it, each standard folder has a fixed meaning: `tasks/main.yml`
is run, `handlers/main.yml` is loaded as handlers, `defaults/main.yml` and `vars/main.yml` are
loaded as variables, and a `template` or `copy` task searches `templates/` or `files/` first, which
is why `src: frr.conf.j2` needs no path.

Roles listed under `roles:` run **before** the play's own `tasks:`. The two variable folders sit at
opposite ends of the precedence order: `defaults/` is the lowest (anything overrides it), `vars/` is
high (above `group_vars`, `host_vars` and play `vars_files`; below block and task vars,
`include_vars`, `set_fact`, role and include parameters, and `-e`). Put
values a project may change in `defaults/`, and values the role depends on to work correctly in
`vars/`. A `meta/main.yml` can list other roles this one depends on, which then run first.

</details>

> **Think about it:** the template trusts `fabric.yml` completely. What check would you add to catch a link whose two ends are not in the same `/31`, before anything is rendered?

```quiz
question: "After moving the data into fabric.yml and the tasks into a role, every task reports ok. What does that prove?"
choices:
  - text: "The refactor rendered byte-for-byte the same configuration, so the network is untouched"
    correct: true
    why: "A safe refactor changes where data lives, not what the routers receive."
  - text: "The role didn't run"
    why: "Task names start with frr :, so the role ran; it simply found nothing to change."
  - text: "Ansible skips roles in check mode"
    why: "This was a real run; ok means each comparison matched."
```

```quiz
question: "log_level is set in the role's defaults and in group_vars. Which value wins?"
choices:
  - text: "The group_vars value, because role defaults have the lowest precedence"
    correct: true
    why: "Role defaults are meant to be overridden by inventory data."
  - text: "The role default, because the role is applied last"
    why: "Order of application doesn't decide; precedence does, and defaults are lowest."
  - text: "Ansible stops with a conflict error"
    why: "Overlapping variables are normal; precedence picks one silently."
```

## Part 2 — An OSPF underlay from one line of data

### Rolling out a protocol to every router

The routers can reach their direct neighbors but not each other's loopbacks: no routing protocol runs. With the fabric in one file, a fabric-wide protocol is a data change plus a template change, reviewed once, applied everywhere.

```show
title: OSPF comes up on every link at once
text: "Live: OSPF on r1–r2 (it runs directly over the Internet Protocol, protocol number 89). Every router gets its OSPF lines in the same run, and Hellos start on all three links."
live:
  link: r1:eth2
  filter: proto 89
  match: Hello
  label: "OSPF Hello"
  color: "#1c7ed6"
simulate:
  - caption: "site.yml reloads each router with its new OSPF lines; each starts sending Hellos on its two fabric links."
    send:
      - {from: r1, to: r2, label: "Hello", color: "#1c7ed6"}
      - {from: r2, to: r3, label: "Hello", color: "#1c7ed6"}
      - {from: r3, to: r1, label: "Hello", color: "#1c7ed6"}
  - caption: "Neighbors exchange their maps and reach Full; every loopback is now reachable."
    send:
      - {from: r2, to: r1, label: "LS Update → Full", color: "#2b8a3e"}
      - {from: r3, to: r2, label: "LS Update → Full", color: "#2b8a3e"}
      - {from: r1, to: r3, label: "LS Update → Full", color: "#2b8a3e"}
```

**Predict.** You will add one line to `fabric.yml` and a few lines to the template. How many lines will `--check --diff` show added to `r1`'s file, and will any be removed?

**Task 2.** Add the OSPF area to the source of truth (the line under `domain`):

```yaml
fabric:
  domain: lab.example
  ospf: {area: 0.0.0.0}
```

and make the template add OSPF wherever `fabric.ospf` is defined. The full `roles/frr/templates/frr.conf.j2`:

```jinja
! {{ ansible_managed }}
frr defaults traditional
hostname {{ inventory_hostname }}
log syslog {{ log_level }}
service integrated-vtysh-config
!
{% for link in fabric.links %}
{% for end, peer in [(link.a, link.b), (link.b, link.a)] if end.node == inventory_hostname %}
interface {{ end.port }}
 description to-{{ peer.node }}
 ip address {{ end.ip }}/{{ link.prefix }}
{% if fabric.ospf is defined %}
 ip ospf area {{ fabric.ospf.area }}
 ip ospf network point-to-point
 ip ospf cost {{ link.cost }}
{% endif %}
exit
!
{% endfor %}
{% endfor %}
interface lo
 ip address {{ fabric.routers[inventory_hostname].loopback }}/32
{% if fabric.ospf is defined %}
 ip ospf area {{ fabric.ospf.area }}
 ip ospf passive
{% endif %}
exit
!
{% if fabric.ospf is defined %}
router ospf
 ospf router-id {{ fabric.routers[inventory_hostname].loopback }}
exit
!
{% endif %}
```

Preview, then apply:

```bash on:controller
ansible-playbook site.yml --check --diff -l r1
ansible-playbook site.yml
```

```text
TASK [frr : Put the rendered configuration on the router] **********************
--- before: /etc/frr/intended/frr.conf
+++ after: /root/.ansible/tmp/ansible-local-6203iwzm2pa/tmprqp5d732/frr.conf.j2
@@ -7,14 +7,26 @@
 interface eth2
  description to-r2
  ip address 10.0.1.0/31
+ ip ospf area 0.0.0.0
+ ip ospf network point-to-point
+ ip ospf cost 10
 exit
 !
 interface eth3
  description to-r3
  ip address 10.0.3.0/31
+ ip ospf area 0.0.0.0
+ ip ospf network point-to-point
+ ip ospf cost 10
 exit
 !
 interface lo
  ip address 10.255.0.1/32
+ ip ospf area 0.0.0.0
+ ip ospf passive
 exit
 !
+router ospf
+ ospf router-id 10.255.0.1
+exit
+!

changed: [r1]
```

The real run shows the template task and the drift check `changed` on all three routers, the drift lists (`Lines To Add` only), and then:

```text
RUNNING HANDLER [frr : reload frr] *********************************************
changed: [r1]
changed: [r2]
changed: [r3]

PLAY RECAP *********************************************************************
r1                         : ok=4    changed=3    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
r2                         : ok=4    changed=3    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
r3                         : ok=4    changed=3    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

Give OSPF a few seconds, then look at `r1` (or run **OSPF neighbors on r1** from **Tests**):

```on:r1
show ip ospf neighbor
```

```vendors
ios-xe:
  cmd: show ip ospf neighbor
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-s1.html
junos:
  cmd: show ospf neighbor
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-ospf-ospf3-neighbor.html
sros:
  cmd: show router ospf neighbor
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-n-commands.html#ai9j784lwf
```

```text
Neighbor ID     Pri State           Up Time         Dead Time Address         Interface                        RXmtL RqstL DBsmL
10.255.0.2        1 Full/-          10.910s           39.090s 10.0.1.1        eth2:10.0.1.0                        0     0     0
10.255.0.3        1 Full/-          10.912s           39.095s 10.0.3.1        eth3:10.0.3.0                        0     0     0
```

```on:r1
show ip route ospf
```

```vendors
junos:
  cmd: |
    show route protocol ospf
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route-protocol.html
sros:
  cmd: |
    show router route-table protocol ospf
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-r-commands.html
```

```text
IPv4 unicast VRF default:
O   10.0.1.0/31 [110/10] is directly connected, eth2, weight 1, 00:00:20
O>* 10.0.2.0/31 [110/20] via 10.0.1.1, eth2, weight 1, 00:00:00
  *                      via 10.0.3.1, eth3, weight 1, 00:00:00
O   10.0.3.0/31 [110/10] is directly connected, eth3, weight 1, 00:00:20
O   10.255.0.1/32 [110/0] is directly connected, lo, weight 1, 00:00:20
O>* 10.255.0.2/32 [110/10] via 10.0.1.1, eth2, weight 1, 00:00:00
O>* 10.255.0.3/32 [110/10] via 10.0.3.1, eth3, weight 1, 00:00:05
```

A last `ansible-playbook site.yml` reports `changed=0` everywhere again.

### What happened

One added line of data and one template change produced 12 added lines in `r1`'s file, and nothing removed: the diff shows exactly what the reviewer approves. `Full/-` means the adjacency is complete and, on a point-to-point link, there is no designated-router role (the `-`). `[110/10]` is OSPF's administrative distance and the path cost: `r3`'s loopback is one link (cost 10) away.

`10.0.2.0/31`, the `r2–r3` link, is reachable at cost 20 through **both** neighbors. So the route has two next hops (equal-cost multipath, marked `*` twice). Every number came from `fabric.yml`: lab 7 changes one of them and watches the path move.

```quiz
question: "On r1, 10.0.2.0/31 (the r2–r3 link) shows [110/20] with two next hops. Why two?"
choices:
  - text: "It is cost 20 through r2 and cost 20 through r3, so OSPF installs both (equal-cost multipath)"
    correct: true
    why: "Each path is one link to a neighbor plus the r2–r3 link, 10 + 10."
  - text: "r1 has two OSPF processes"
    why: "There is one process; the two next hops come from two equal paths."
  - text: "110 and 20 are the two next hops' costs"
    why: "110 is OSPF's administrative distance, and 20 is the path cost."
```

```quiz
question: "What does Full/- mean for r1's OSPF neighbors?"
choices:
  - text: "The adjacency is complete, and on a point-to-point link there is no designated router role"
    correct: true
    why: "The dash stands for no designated router (DR) or backup designated router (BDR) role on that network type."
  - text: "The adjacency is full but the neighbor is down"
    why: "Full means fully adjacent; a down neighbor wouldn't be listed as Full."
  - text: "The neighbor's router ID is unknown"
    why: "The router ID is shown in its own column; the dash is about the DR role."
```

## Implementation notes

- **Roles versus collections.** A role packages one job; a collection packages roles, modules and plug-ins for distribution (`ansible-galaxy collection install`). This lab's role lives in the project and needs no Galaxy.
- **`ip ospf passive` per interface** is FRR's interface-level form (FRR 8 and later); `passive-interface lo` under `router ospf` does the same. SR Linux and most commercial routers set passive per interface under the OSPF instance.
- **Why OSPF lines are per interface.** FRR also accepts `network 10.0.0.0/8 area 0` under `router ospf`, which matches interfaces by address. Per-interface `ip ospf area` keeps each interface's OSPF state next to its address in the rendered file, so a diff shows exactly which link changed.

## Summary

- A source of truth is the one place where the intended network is written down. Each fact appears once, and both ends of a link are derived from the same line.
- It holds the intended state, not a copy of what the routers report. Otherwise a wrong hand edit would become the new truth.
- A role bundles the tasks, handlers, templates and default values for one job, so a playbook only names it.
- Role defaults are meant to be overridden: here the value in the group variables beat the role's default.
- You moved three files of per-router data into one file and the logic into a role. Every router reported no change, which is the proof that the refactor is safe.
- One added line of data and one template change rolled out OSPF to all three routers, and the preview showed exactly the lines to be added.
- A point-to-point OSPF link has no designated router, and Full means the two routers' maps are synchronized.
- r1 reaches the r2–r3 link at cost 20 through both neighbors, so the route has two next hops.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Source of truth | the one place where the intended state of the network is written down | A source of truth |
| Role | a folder with a fixed layout that bundles everything for one job | Roles |
| Role defaults | the role's own values, meant to be overridden | Roles |
| Refactoring | changing how the code is organized without changing what it produces | A safe refactor changes nothing |
| Link-state routing | each router floods a description of its links, so every router builds the same map | OSPF in one paragraph |
| Path cost | the sum of the link costs along a path | OSPF in one paragraph |
| Full | the neighbor state reached when two routers' maps are synchronized | OSPF in one paragraph |
| Passive interface | an interface that is advertised but sends no Hellos | OSPF in one paragraph |
| Equal-cost multipath | a route with more than one next hop, because the paths cost the same | Part 2 — An OSPF underlay from one line of data |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check auto-iac-roles
```

## Security lens

- The source of truth now controls every router at once: one bad merge to `fabric.yml` reconfigures the whole fabric. Protect it with review, and roll changes out in waves (`-l r1` first).
- These OSPF adjacencies are unauthenticated: any device plugged into a fabric link could join the routing domain. Notice it in `show ip ospf neighbor` (an unknown neighbor ID).
- Stop it: add OSPF authentication (`ip ospf message-digest-key`, or keychain-based cryptographic authentication) to the template, with the key in `ansible-vault`, never in `fabric.yml`.

## Further consideration

1. `fabric.yml` stores both end addresses of each link. You could store only the subnet and compute the ends. What would you gain, and what would become harder for a human reading the file?
2. A role is reused across projects. What belongs in `defaults/` (overridable) and what must never be overridden by a project's `group_vars`?
3. Rolling OSPF out to all routers in one run worked here. On a live network, in which order would you enable it, and why does the order matter less for OSPF than for, say, an access control list?
4. The source of truth is a YAML file in git. When would you move it to a database such as NetBox, and what new failure modes would that bring?

## Reference

- [Ansible: Roles](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_reuse_roles.html): role layout, defaults precedence (Concepts, Task 1).
- [Ansible: Using variables, `vars_files`](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_variables.html#defining-variables-in-included-files-and-roles): loading `fabric.yml` into the play (Task 1).
- [Jinja2: For loops with filtering](https://jinja.palletsprojects.com/en/stable/templates/#for): `for … if …` in the template (Concepts).
- [RFC 2328](https://www.rfc-editor.org/rfc/rfc2328.html): Hello packets (§9.5), the neighbor state machine and `Full` (§10, §10.1), default timers (Appendix C.3), and router-LSA links for point-to-point interfaces, including the stub link for the subnet (§12.4.1.1) (Concepts, Going deeper, Task 2).
- [Ansible: Using variables, variable precedence](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_variables.html#understanding-variable-precedence): role defaults (level 2) and role vars (level 15) of 22 (Going deeper).
- [FRR: OSPFv2](https://docs.frrouting.org/en/latest/ospfd.html): `ip ospf area`, `ip ospf network point-to-point`, `ip ospf passive`, `ip ospf cost` (Task 2).
- [RFC 2328, OSPF Version 2](https://www.rfc-editor.org/rfc/rfc2328.html#section-1), again: front matter (J. Moy, Ascend Communications, April 1998); §1, developed by the OSPF working group of the Internet Engineering Task Force, "a departure from the Bellman-Ford base", "responds quickly to topology changes, yet involves small amounts of routing protocol traffic"; §1.1, "an identical database", "by flooding"; §1.2, the designated router (Introduction; Concepts, OSPF).
- [Ansible Galaxy user guide](https://docs.ansible.com/ansible/latest/galaxy/user_guide.html): Galaxy as "a free site for finding, downloading, and sharing community developed collections and roles" (Concepts, roles).
- [NetBox: Introduction](https://netboxlabs.com/docs/netbox/introduction/): "the desired state of a network versus its operational state"; live import "strongly discouraged"; Jeremy Stretch, DigitalOcean, 2015, open source in June 2016 (Introduction; Concepts, source of truth).
