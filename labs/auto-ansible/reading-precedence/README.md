# Where a variable's value comes from: Ansible's precedence

## Introduction

**Where we are.** `ans-primer` tells Ansible's story: a tool that makes machines
match a state described in playbooks and reaches them over Secure Shell (SSH) with nothing installed on them.
Its section "Where a variable's value comes from" gave the short version of this lesson.

**What precedence is, and the problem it solves.** A playbook's tasks and templates take their values from
variables, and the same variable can be set in many places: a role's defaults, the inventory's group and host
files, the play, the command line. Each host must still end up with exactly one value, so Ansible needs a fixed
rule for which place wins. Its documentation gives that rule as 22 levels, from least to greatest: command-line
values such as the user name given with `-u`, which "are not variables", sit at the bottom, and extra vars,
which "always win precedence", at the top
([Using variables: understanding variable precedence](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_variables.html#understanding-variable-precedence)).

**Where this lesson fits.** This is the second lesson of the module `auto-ansible`, a reading between
`ans-primer` and the hands-on series that starts with `ans-play-linux-hosts`. It goes through the order level
by level and ends with a method for finding which value a host got, which `ans-troubleshooting` expects you to
use.

## Before you start

- `ans-primer`: what a play, a task, a role and the inventory are, and a short version of this lesson.
- `auto-iac-templates` and `auto-iac-roles` (`auto-iac-intro`, recommended): `group_vars`, `host_vars` and role
  defaults in use on FRRouting (FRR) routers. This lesson doesn't need them, but it builds on what they showed.

It helps to be able to read YAML, the format of every file shown here: names, values, and names nested under
other names.

## The big picture

Setting one variable in several places is normal, and it is good design. A role ships a sensible default. The
team sets the value most servers need in a group file. One server is different, so its own file says so. And
on the day of an emergency change, someone types the value on the command line. Four places, one name, and
each host needs exactly one value.

Think of a stack of transparent sheets on a light table. Ansible lays every source down in a fixed order, the
weakest at the bottom, and for each host you read the value on the top sheet that has one. The order never
changes and nothing warns you when a higher sheet covers yours. The usual surprise isn't a wrong rule: it is a
sheet you didn't know was in the stack.

Ansible's own documentation is candid that the stack is a safety net more than a design tool. Its
advice is that "teams and projects that agree on guidelines for defining variables" usually "avoid
variable precedence concerns", and, plainly: "You should define each variable in one place. Determine where
to define a variable, and keep it simple."

Where a value must be set in more than one place, it suggests
choosing by how you expect to override it: "Instead of worrying about variable precedence, we encourage you
to think about how easily or how often you want to override a variable when deciding where to set it"
([Using variables: where should I put a variable?](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_variables.html#variable-precedence-where-should-i-put-a-variable)).
The documentation lists the order without saying why each level sits where it does, so this lesson
doesn't guess at reasons either.

The same page turns that into a few habits, each one a sheet with a job:

- defaults in a role, "to avoid undefined-variable errors";
- common values in the group file for all hosts, and values that differ by place or purpose in a group's
  own file, which overrides it, because "all groups are children of the all group";
- a host's own file only for the one host that really differs, such as one server with a different time
  server;
- values passed to a role when it is called, "for maximum clarity, flexibility, and visibility".

This lesson goes through the stack from the bottom, then gives a method for finding which sheet a value came
from. The troubleshooting lab, `ans-troubleshooting`, expects you to use it.

```play
zoom: next
say: >-
  Setting one variable in several places is normal, and it is good design. A role ships a sensible default.
  The team sets the value most servers need in a group file. One server is different, so its own host file
  says so. And on the day of an emergency change, someone types the value on the command line. Four places,
  one name, and each host needs exactly one value. Think of a stack of transparent sheets on a light table.
  Ansible lays every source down in a fixed order, with the weakest at the bottom. For each host, you read the
  value on the top sheet that has one. Here is the stack, from the bottom up. At the very bottom are
  command-line options such as dash u, which are not variables at all. Then the role's defaults. Then the
  inventory: group vars first, then host vars. Then facts, what Ansible found out about the host. Then the
  play's own vars. Then role vars, and block and task vars. Then what tasks set while the play runs: set
  fact, and registered results. And at the top, extra vars, given with dash e, which always win. The order
  never changes, and nothing warns you when a higher sheet covers yours. So the usual surprise isn't a wrong
  rule. It is a sheet you didn't know was in the stack. This lesson goes through the stack from the bottom,
  then gives a method for finding which sheet a value came from.
mark: ["(none)", role defaults, "inventory: group_vars, then host_vars", ~, "extra vars (-e): always win",
  [role defaults, "inventory: group_vars, then host_vars", "extra vars (-e): always win"], "(none)",
  "command-line options (-u): not variables", "extra vars (-e): always win", "(none)",
  "command-line options (-u): not variables", role defaults, "inventory: group_vars, then host_vars", facts,
  play vars, "role vars, block and task vars", set_fact and registered results, "extra vars (-e): always win",
  "(none)", ~, ~, "command-line options (-u): not variables"]
```

```mermaid
%%{init: {"flowchart": {"rankSpacing": 14}}}%%
flowchart BT
  A["command-line options (-u): not variables"] --> B["role defaults"]
  B --> C["inventory: group_vars, then host_vars"]
  C --> D["facts"]
  D --> E["play vars"]
  E --> F["role vars, block and task vars"]
  F --> G["set_fact and registered results"]
  G --> H["extra vars (-e): always win"]
```

```show
title: "Four sheets for web_port, one value for web2"
text: "The lesson's project sets web_port in four places. Lay the sheets down from the bottom and read the top one."
simplifies: "Four of the five sources in the project; role vars come later in this lesson."
scene: {type: table, from: "throwaway web1/web2 project on the ans-play ctl, ansible-core 2.19.11 (Dec 21)"}
tables:
  "web_port for web2":
    columns: [sheet, level, sets]
    rows:
      - [role defaults, "2", "80"]
      - [group_vars/webservers, "6", "8080"]
      - [host_vars/web2, "9", "8081"]
      - ["-e on the command line", "22", "9000"]
simulate:
  - caption: "The role ships a default, 80, at the bottom of the stack."
    mark: {"web_port for web2": {role defaults: info}}
  - caption: "The team's group file says 8080 for every web server, and covers it."
    mark: {"web_port for web2": {role defaults: muted, group_vars/webservers: info}}
  - caption: "web2 is different, so its own file says 8081: a higher sheet."
    mark: {"web_port for web2": {group_vars/webservers: muted, host_vars/web2: info}}
  - caption: "On the day of an emergency change someone types -e web_port=9000: the top sheet. web2 gets 9000, and no message says three values were covered."
    mark: {"web_port for web2": {host_vars/web2: muted, "-e on the command line": ok}}
```

## Concepts for this lesson

- **Variable.** A name with a value that tasks and templates use: `web_port: 8080`.
- **Inventory source.** Where Ansible reads its hosts and groups: a file such as `inventory.yml`, or a
  program that prints them.
- **`group_vars` and `host_vars`.** Folders of YAML files named after a group or a host, holding that group's
  or host's variables. They can sit next to the inventory or next to the playbook.
- **Role defaults and role vars.** A role's `defaults/main.yml` holds "very low precedence values"; its
  `vars/main.yml` holds "high precedence variables provided by the role to the play".
- **Fact.** Something Ansible found out about a host, such as its operating system, gathered at the start of a
  play.
- **`set_fact` and `register`.** Two ways a task can create a variable while the play runs: `set_fact` sets
  one directly, `register` keeps a task's result under a name.
- **Extra vars.** Variables given on the command line with `-e` (`--extra-vars`).
- **Merge and flatten.** What Ansible does before a play: in its documentation's words it "merges and flattens
  variables to the specific host", so each host has one value per name.

```play
wait: 1
```

## The whole order

Ansible's documentation gives "the order of precedence from least to greatest (the last listed variables
override all other variables)". Here it is, grouped, with where you would write each one:

```play
zoom: next
say: >-
  Ansible's documentation lists every source in one order, from least to greatest, and the last one listed
  overrides all the others. Here it is as twenty-two levels, with where you would write each one. Level 1 is
  the command line's own options, such as dash u for the login user, and the documentation says these are
  not variables. Level 2 is the role's defaults, in the role's defaults folder. Levels 3 to 10 are the
  inventory. First the group vars: those written inside the inventory itself, then the all group's file,
  then each named group's file. Then the host vars: those inside the inventory, then each host's own file.
  Level 11 is the facts gathered from the host. Levels 12 to 14 are the play's own vars. Level 15 is role
  vars, in the role's vars folder. Then come block and task vars, include vars, and the registered vars and
  set fact that tasks create while the play runs. Role and include parameters come next. And at level 22,
  extra vars, given with dash e, always win.
mark: ["(none)", ~, ["1", 'command-line values such as -u my_user ("these are not variables")'], ["2", role defaults],
  ["inventory file or script group vars", "inventory group_vars/all", "playbook group_vars/all",
   "inventory group_vars/*", "playbook group_vars/*", "inventory file or script host vars",
   "inventory host_vars/*", "playbook host_vars/*"],
  ["inventory file or script group vars", "inventory group_vars/all", "playbook group_vars/all",
   "inventory group_vars/*", "playbook group_vars/*"],
  ["inventory file or script host vars", "inventory host_vars/*", "playbook host_vars/*"],
  "host facts and cached set_fact", "play vars, vars_prompt, vars_files", role vars,
  ["block vars, task vars", include_vars, registered vars and set_fact], "role params, include params",
  ["22", 'extra vars (-e), which "always win precedence"']]
```

| Level | Source | You write it in |
|---|---|---|
| 1 | command-line values such as `-u my_user` ("these are not variables") | the `ansible-playbook` command |
| 2 | role defaults | `roles/<role>/defaults/main.yml` |
| 3 | inventory file or script group vars | the inventory itself, under a group |
| 4 | inventory `group_vars/all` | `group_vars/all.yml` next to the inventory |
| 5 | playbook `group_vars/all` | `group_vars/all.yml` next to the playbook |
| 6 | inventory `group_vars/*` | `group_vars/<group>.yml` next to the inventory |
| 7 | playbook `group_vars/*` | `group_vars/<group>.yml` next to the playbook |
| 8 | inventory file or script host vars | the inventory itself, under a host |
| 9 | inventory `host_vars/*` | `host_vars/<host>.yml` next to the inventory |
| 10 | playbook `host_vars/*` | `host_vars/<host>.yml` next to the playbook |
| 11 | host facts and cached `set_fact` | gathered from the host |
| 12–14 | play `vars`, `vars_prompt`, `vars_files` | the play |
| 15 | role vars | `roles/<role>/vars/main.yml` |
| 16–17 | block vars, task vars | a `block:` or a task's own `vars:` |
| 18 | `include_vars` | a task that loads a file |
| 19 | registered vars and `set_fact` | a task, while the play runs |
| 20–21 | role params, include params | `roles:` with arguments, `include_role`, `include_tasks` |
| 22 | extra vars (`-e`), which "always win precedence" | the `ansible-playbook` command |

Three rules sit beside the list. "Within any section, redefining a var overrides the previous instance." "If
multiple groups have the same variable, the last one loaded wins." And variables that come from next to the
playbook "override the variables" from next to the inventory, which is why each playbook level sits just
above its inventory twin.

You don't need to remember 22 lines. Remember the shape: general before specific (role defaults, then
`all`, then a group, then a host), written before computed (inventory, then play and role, then what tasks
set), and the command line's `-e` above everything.

```play
zoom: same
say: >-
  Three rules sit beside the list. Within any one section, redefining a variable overrides the one before.
  If several groups set the same variable, the last one loaded wins. And variables from next to the playbook
  override those from next to the inventory, which is why each playbook level sits just above its inventory
  twin. You don't need to remember twenty-two lines. Remember the shape. General before specific: role
  defaults, then the all group, then a group, then a host. Written before computed: the inventory, then the
  play and the role, then what tasks set. And dash e on the command line, above everything.
mark: ["(none)", ~, ["inventory group_vars/*", "playbook group_vars/*"],
  ["inventory group_vars/all", "playbook group_vars/all", "inventory group_vars/*", "playbook group_vars/*",
   "inventory host_vars/*", "playbook host_vars/*"], "(none)", ~,
  [role defaults, "inventory group_vars/all", "inventory group_vars/*", "inventory host_vars/*"],
  ["inventory host_vars/*", "play vars, vars_prompt, vars_files", role vars, registered vars and set_fact],
  ["22", 'extra vars (-e), which "always win precedence"']]
```

```play
show: next
think: 4
wait: 1
say: >-
  Now watch one name, web port, on one host, web2, in a small project made for this lesson. Each step adds one
  file and runs the play's debug task again. The role's defaults say web port is 80, and the debug task
  prints 80. Nothing else sets it yet, so web2 gets 80. Next, the webservers group file sets 8080. Group
  variables sit above role defaults, so web2 now gets 8080. Then web2's own host file sets 8081. Host
  variables beat group variables, so web2 gets 8081. Now the role's vars file also sets web port, to 80. Role
  vars sit at level 15, above every inventory file, so web2 gets 80 again. And the host file now seems to do
  nothing. Last, someone runs the play with dash e, setting web port to 9000. What does web2 get?
card: [0, ~, 1, ~, 2, ~, 3, ~, 4, ~, ~, ~, ~]
mark: ["(none)", ~, role defaults, ~, group_vars/webservers, ~, host_vars/web2, ~, role vars, ~, host_vars/web2,
  role vars, ~]
```

```show
title: Five sheets for one name on web2
text: "Step through every place a project sets web_port, from the bottom of the stack up, and watch what web2 really gets."
simplifies: "One variable and one host, in a small project made for this lesson; each step adds one file and runs the play's debug task again. Levels are from the precedence list above."
scene:
  - {type: terminal, host: "root@ctl: /tmp/prec", prompt: "#", from: "throwaway web1/web2 project on the ans-play ctl, ansible-core 2.19.11 (Dec 21)"}
  - {type: table}
tables:
  "web_port on web2":
    columns: [source, level, sets]
    rows: []
simulate:
  - caption: "The role's defaults say web_port is 80. Nothing else sets it yet, so web2 gets 80."
    run:
      cmd: ansible-playbook -i inventory.yml site.yml
      out: |
        TASK [web : Show the web_port this host really got] ****************************
        ok: [web2] => {
            "web_port": 80
        }
      hl: {'"web_port": 80': info}
    tables: {"web_port on web2": {set: [[role defaults, "2", "80"]]}}
    mark: {"web_port on web2": {role defaults: ok}}
  - caption: "group_vars/webservers.yml sets 8080. Group variables sit above role defaults, so web2 now gets 8080."
    run:
      cmd: ansible-playbook -i inventory.yml site.yml
      out: |
        TASK [web : Show the web_port this host really got] ****************************
        ok: [web2] => {
            "web_port": 8080
        }
      hl: {'"web_port": 8080': info}
    tables: {"web_port on web2": {set: [[group_vars/webservers, "6", "8080"]]}}
    mark: {"web_port on web2": {role defaults: muted, group_vars/webservers: ok}}
  - caption: "web2's own file, host_vars/web2.yml, sets 8081. Host variables beat group variables, so web2 gets 8081."
    run:
      cmd: ansible-playbook -i inventory.yml site.yml
      out: |
        TASK [web : Show the web_port this host really got] ****************************
        ok: [web2] => {
            "web_port": 8081
        }
      hl: {'"web_port": 8081': ok}
    tables: {"web_port on web2": {set: [[host_vars/web2, "9", "8081"]]}}
    mark: {"web_port on web2": {group_vars/webservers: muted, host_vars/web2: ok}}
  - caption: "The role's vars/main.yml also sets web_port: 80. Role vars sit at level 15, above every inventory file, so web2 gets 80 again, and host_vars/web2 now seems to do nothing."
    run:
      cmd: ansible-playbook -i inventory.yml site.yml
      out: |
        TASK [web : Show the web_port this host really got] ****************************
        ok: [web2] => {
            "web_port": 80
        }
      hl: {'"web_port": 80': warn}
    tables: {"web_port on web2": {set: [[role vars, "15", "80"]]}}
    mark: {"web_port on web2": {host_vars/web2: muted, role vars: warn}}
  - caption: "With -e web_port=9000, extra vars win over everything: 9000. It prints in quotes because a value given with -e this way is a string."
    run:
      cmd: ansible-playbook -i inventory.yml site.yml -e web_port=9000
      out: |
        TASK [web : Show the web_port this host really got] ****************************
        ok: [web2] => {
            "web_port": "9000"
        }
      hl: {'"web_port": "9000"': ok}
    tables: {"web_port on web2": {set: [["-e on the command line", "22", "9000"]]}}
    mark: {"web_port on web2": {role vars: muted, "-e on the command line": ok}}
```

```play
show: Five sheets for one name on web2
say: >-
  web2 gets 9000. Extra vars win over everything, every time. It prints in quotes, because a value given with
  dash e this way is a string.
card: [5, ~, ~]
mark: ["-e on the command line", ~, '"web_port": "9000"']
```

```quiz
question: "A role's defaults/main.yml sets ntp_server, and group_vars/all.yml sets it too. Which value do the hosts get?"
choices:
  - text: "The group_vars/all.yml value: role defaults are below every other source"
    correct: true
    why: "Role defaults are level 2, and the roles documentation says any other variable source overrides them; group_vars/all is above them."
  - text: "The role default, because the role is the code that uses the variable"
    why: "Who uses a variable doesn't matter; only where it is set. Defaults exist to be overridden."
  - text: "Ansible stops with an error about the duplicate"
    why: "Setting a name in several places is normal; precedence picks one without a message."
```

## Inside the inventory: parents, children and two groups at once

A host can be in many groups: web2 is in `webservers` and also in `paris`, the site it stands in. Groups
can be children of other groups, and every group is a child of `all`. For the inventory's own variables the
documentation gives the order "from lowest to highest": the `all` group, a parent group, a child group, the
host. More specific wins, as on the sheets.

```play
zoom: next
say: >-
  A host can be in many groups. Here, web2 is in webservers, and also in paris, the site it stands in. Groups
  can be children of other groups, and every group is a child of the all group. For the inventory's own
  variables, the order from lowest to highest is the all group, then a parent group, then a child group, and
  then the host. More specific wins, just as on the sheets. But paris and webservers are at the same level,
  so there is no parent and child to decide between them.
mark: ["(none)", [web2, webservers, paris], all, [all, web2], web2, [paris, webservers]]
```

```mermaid
flowchart TD
  all["all"] --> paris["paris"]
  all --> webs["webservers"]
  paris --> web2["web2"]
  webs --> web2
```

Two groups at the same level have no parent and child to decide between them. Then "Ansible merges groups at
the same parent/child level in alphabetical order", and "variables from the last group that Ansible loads
overwrite variables from the previous groups". `paris` comes before `webservers` in the alphabet, so if both
set `ntp_server`, web2 gets the `webservers` value. Rename the site group `zurich`, and the answer changes.
Nothing about the data changed, only a name.

```play
zoom: same
say: >-
  Then Ansible merges groups at the same level in alphabetical order, and the last group it loads overwrites
  the ones before. Paris comes before webservers in the alphabet, so if both set the NTP server, web2 gets the
  webservers value. Rename the site group zurich, and the answer changes. Nothing about the data changed,
  only a name.
mark: [[paris, webservers], webservers, paris, "(none)"]
```

To decide it on purpose, set `ansible_group_priority` on a group. It "defaults to `1`", and "the larger the
number, the later Ansible merges the group, giving it higher priority". One catch: you can set it "only in an
inventory source, not in `group_vars/`".

```play
show: next
think: 4
wait: 1
say: >-
  Watch it on web2, in the same small project. Ansible's group tree shows web2 in webservers and in paris.
  Both are children of all and of nothing else, so they sit at the same level. Ansible merges them in
  alphabetical order: paris first, then webservers, which overwrites it. So web2 gets the webservers group's
  server. To decide it on purpose, set ansible group priority on a group. It defaults to 1, and the larger the
  number, the later Ansible merges the group, giving it higher priority. One catch: you can set it only in an
  inventory source, not in a group vars file. The team wants the site to win, so in the inventory file, paris
  gets priority 10, and webservers keeps the default, 1. Which group is merged last now?
card: [0, 1, ~, 2, ~, ~, ~, ~, 3, ~]
mark: ["(none)", ["@webservers", "@paris"], ~, "@webservers", ntp.corp.example, "(none)", ~, ~,
  "ansible_group_priority: 10", ~]
```

```show
title: web2 is in two groups that disagree
text: "paris and webservers both set ntp_server. Watch the merge order decide, then ansible_group_priority."
simplifies: "The same small project; group_vars/paris.yml and group_vars/webservers.yml each set ntp_server. The inventory file is cut to the lines that change."
scene:
  - {type: terminal, host: "root@ctl: /tmp/prec", prompt: "#", from: "throwaway web1/web2 project on the ans-play ctl, ansible-core 2.19.11 (Dec 21)"}
  - type: tree
    layout: outline
    from: "throwaway web1/web2 project on the ans-play ctl, ansible-inventory --graph (Dec 21)"
    nodes:
      - {id: all, label: "@all"}
      - {id: ungrouped, parent: all, label: "@ungrouped"}
      - {id: webservers, parent: all, label: "@webservers"}
      - {id: w-web1, parent: webservers, label: web1}
      - {id: w-web2, parent: webservers, label: web2}
      - {id: paris, parent: all, label: "@paris"}
      - {id: p-web2, parent: paris, label: web2}
simulate:
  - caption: "The group tree: web2 is in webservers and in paris. Both are children of all and of nothing else, so they are at the same level."
    run:
      cmd: ansible-inventory -i inventory.yml --graph
      out: |
        @all:
          |--@ungrouped:
          |--@webservers:
          |  |--web1
          |  |--web2
          |--@paris:
          |  |--web2
      hl: {"@webservers": info, "@paris": info}
    mark: {webservers: {text: ntp.corp.example, tone: info}, paris: {text: ntp1.paris.example, tone: info}}
  - caption: "Ansible merges groups at the same level in alphabetical order: paris first, then webservers, which overwrites it. web2 gets the webservers group's server."
    run:
      cmd: ansible -i inventory.yml web2 -m ansible.builtin.debug -a var=ntp_server
      out: |
        web2 | SUCCESS => {
            "ntp_server": "ntp.corp.example"
        }
      hl: {"ntp.corp.example": ok}
    mark: {webservers: {text: "merged last: wins", tone: ok}, paris: {text: "merged first", tone: muted}}
  - caption: "The team wants the site to win. In the inventory file, paris gets ansible_group_priority: 10. webservers keeps the default, 1."
    run:
      cmd: grep -A2 "paris:" inventory.yml
      out: |
            paris:
              vars:
                ansible_group_priority: 10
      hl: {"ansible_group_priority: 10": info}
    mark: {paris: {text: priority 10, tone: info}, webservers: {text: priority 1, tone: info}}
  - caption: "The larger number is merged later, so paris now overwrites webservers. web2 gets the site's server, whatever the groups are called."
    run:
      cmd: ansible -i inventory.yml web2 -m ansible.builtin.debug -a var=ntp_server
      out: |
        web2 | SUCCESS => {
            "ntp_server": "ntp1.paris.example"
        }
      hl: {"ntp1.paris.example": ok}
    mark: {paris: {text: "merged last: wins", tone: ok}, webservers: {text: overwritten, tone: muted}}
```

```play
show: web2 is in two groups that disagree
say: >-
  Paris is merged last now. The larger number is merged later, so paris now overwrites webservers. And web2
  gets the site's server, whatever the groups are called.
card: [4, ~, ~]
mark: ["@paris", ~, ntp1.paris.example]
```

```quiz
question: "web2 is in groups db and paris, both directly under all, and both set backup_dir. Nobody set ansible_group_priority. Which value does web2 get?"
choices:
  - text: "paris's value: same-level groups merge alphabetically and the last one loaded wins"
    correct: true
    why: "db is merged first and paris second, so paris overwrites it."
  - text: "db's value, because it comes first"
    why: "Coming first means being overwritten: the last group loaded wins."
  - text: "Whichever group's file was edited most recently"
    why: "File dates play no part; the order is the alphabet unless ansible_group_priority says otherwise."
```

## Next to the inventory, or next to the playbook

`group_vars` and `host_vars` folders can sit in two places: next to the inventory source, or next to the
playbook. Ansible reads both, and those "relative to the playbook override" those next to the inventory. A
project that keeps one inventory for several playbooks can put shared values beside the inventory and a
playbook's own values beside the playbook.

The same name in both places is where it gets confusing, because the file you open first may be the one that
loses. A variable written inside the inventory file under a group (level 3) also loses to that group's
`group_vars/<group>.yml` (level 6). The habit that avoids all of this: pick one kind of place for each
variable and keep it there.

```play
zoom: next
say: >-
  Group vars and host vars folders can sit in two places: next to the inventory, or next to the playbook.
  Ansible reads both, and the ones next to the playbook override the ones next to the inventory. So a
  project that keeps one inventory for several playbooks can put shared values beside the inventory, and
  each playbook's own values beside the playbook. The same name in both places is where it gets confusing,
  because the file you open first may be the one that loses. And a variable written inside the inventory
  file, under a group, is level 3, so it also loses to that group's own group vars file, at level 6. The
  habit that avoids all of this: pick one kind of place for each variable, and keep it there.
mark: [["group_vars next to the inventory: level 6", "group_vars next to the playbook: level 7"],
  "group_vars next to the playbook: level 7",
  ["group_vars next to the inventory: level 6", "group_vars next to the playbook: level 7"],
  "group_vars next to the inventory: level 6",
  ["inside the inventory file, under the group: level 3", "group_vars next to the inventory: level 6"], "(none)"]
```

```mermaid
flowchart BT
  A["inside the inventory file, under the group: level 3"] --> B["group_vars next to the inventory: level 6"]
  B --> C["group_vars next to the playbook: level 7"]
```

```show
title: "Two group_vars folders in one project"
text: "A project with one inventory for several playbooks. Both folders set the same name for the webservers group."
simplifies: "Folder names only; the levels are the documentation's precedence list."
scene:
  type: tree
  layout: outline
  nodes:
    - {id: proj, label: "project/"}
    - {id: inv, label: "inventory/", parent: proj}
    - {id: invf, label: "inventory.yml (level 3)", parent: inv}
    - {id: igv, label: "group_vars/ (level 6)", parent: inv}
    - {id: pb, label: "site.yml", parent: proj}
    - {id: pgv, label: "group_vars/ (level 7)", parent: proj}
simulate:
  - caption: "A value written in inventory.yml under the group is level 3, the lowest of the three."
    mark: {invf: {text: loses, tone: muted}}
  - caption: "group_vars next to the inventory is level 6: it covers the inventory file's value."
    mark: {igv: {text: covers level 3, tone: info}}
  - caption: "group_vars next to the playbook is level 7, so it wins, though it may be the file you open last."
    mark: {pgv: {text: wins, tone: ok}}
  - caption: "The habit: pick one kind of place for each variable, and keep it there. Then there is only one sheet to find."
    mark: {pb: {text: one place per name, tone: ok}}
```

## Dictionaries are replaced, not merged

Variables can be dictionaries, a group of named values under one name (`py-primer` explains the shape). Say
the group file sets the SSH server's settings:

```play
zoom: next
say: >-
  Variables can be dictionaries: a group of named values under one name. Say the webservers group file sets
  the SSH server's settings: the port, 22, and whether root may log in, no.
mark: ["(none)", ["port: 22", 'permit_root_login: "no"']]
```

```yaml
# group_vars/webservers.yml
sshd:
  port: 22
  permit_root_login: "no"
```

and web2's file changes only the port:

```play
zoom: next
say: >-
  And web2's own host file changes only the port, to 2222. You might expect web2 to get both keys, with only
  the port changed. It doesn't.
mark: ["port: 2222", ~, ~]
```

```yaml
# host_vars/web2.yml
sshd:
  port: 2222
```

You might expect web2 to get both keys, with the port changed. It doesn't. Ansible's setting for this,
`DEFAULT_HASH_BEHAVIOUR`, defaults to `replace`: "any variable that is defined more than once is overwritten
using the order from variable precedence rules (highest wins)". The whole dictionary from `host_vars` covers
the one from `group_vars`, and web2's `sshd` has only `port`. A template that reads
`sshd.permit_root_login` then finds nothing there for web2.

There is a `merge` choice for that setting, and the documentation warns against it: changing it "is fragile
and makes your content (plays, roles, collections) nonportable", and "new projects should avoid 'merge'".
The portable fixes are to use flat names (`sshd_port`, `sshd_permit_root_login`), or to merge on purpose
with the `ansible.builtin.combine` filter, which creates "a dictionary … as a result of merging existing
dictionaries" (add `recursive=true` for nested ones).

```play
show: next
say: >-
  Ask the inventory what each host ends up with. web1 has only the group file, so it gets the whole
  dictionary, with port 22 and root login off. web2's host file sets the same dictionary again, with only
  the port. Host variables win, and Ansible's setting for this, the hash behavior, defaults to replace. So
  the whole dictionary is swapped, and root login is gone: web2's SSH settings have only the port. A template
  that reads whether root may log in then finds nothing there for web2, while web1 is fine. The group's
  setting quietly didn't reach web2. There is a merge choice for that setting, but the documentation warns
  against it: changing it is fragile, it makes your content nonportable, and new projects should avoid it.
  One portable fix is flat names, one name for the port in web2's host file and another for root login in the
  group file, so each is its own variable and web2 keeps both. The other is to merge on purpose, with the
  combine filter, which builds a dictionary by merging existing ones, and with recursive set to true for
  nested ones.
card: [0, 1, 2, ~, ~, 3, ~, ~, 4, ~]
mark: ["(none)", web1, web2, ~, "(not set)", ~, ~, "(none)", "sshd_port=2222 sshd_permit_root_login=no", "(none)"]
```

```show
title: "The sshd dictionary on web1 and web2"
text: Step through what each host ends up with when host_vars sets part of a dictionary.
simplifies: "The same small project, with the two files shown above; web1 has no host file. jq -c prints each dictionary on one line."
scene:
  - {type: terminal, host: "root@ctl: /tmp/prec", prompt: "#", from: "throwaway web1/web2 project on the ans-play ctl, ansible-core 2.19.11 (Dec 21)"}
  - {type: table}
tables:
  "sshd as each host sees it":
    columns: [host, port, permit_root_login]
    rows: []
simulate:
  - caption: "web1 has only the group file, so it gets the whole dictionary: port 22 and root login off."
    run:
      cmd: ansible-inventory -i inventory.yml --host web1 | jq -c .sshd
      out: '{"permit_root_login":"no","port":22}'
      hl: {'"permit_root_login":"no"': ok}
    tables: {"sshd as each host sees it": {set: [[web1, "22", '"no"']]}}
  - caption: "web2's host file sets sshd again, with only port. Host variables win, and the default behavior is replace: the whole dictionary is swapped, so permit_root_login is gone."
    run:
      cmd: ansible-inventory -i inventory.yml --host web2 | jq -c .sshd
      out: '{"port":2222}'
      hl: {'{"port":2222}': warn}
    tables: {"sshd as each host sees it": {set: [[web2, "2222", "(not set)"]]}}
    mark: {"sshd as each host sees it": {web2: warn}}
  - caption: "A template that writes PermitRootLogin from sshd.permit_root_login finds nothing for web2, while web1 is fine. The group's setting quietly didn't reach web2."
  - caption: "With flat names (sshd_port in host_vars/web2.yml, sshd_permit_root_login in the group file) each name is its own variable, and web2 keeps both."
    run:
      cmd: ansible -i inventory.yml web2 -m ansible.builtin.debug -a 'msg="sshd_port={{ sshd_port }} …"'
      out: |
        web2 | SUCCESS => {
            "msg": "sshd_port=2222 sshd_permit_root_login=no"
        }
      hl: {"sshd_port=2222 sshd_permit_root_login=no": ok}
    tables: {"sshd as each host sees it": {set: [[web2, "2222", '"no"']]}}
    mark: {"sshd as each host sees it": {web2: ok}}
```

```quiz
question: "group_vars/all.yml sets users: {alice: admin, bob: dev}, and group_vars/webservers.yml sets users: {carol: dev}. Who is in users on a web server?"
choices:
  - text: "Only carol: the group's dictionary replaces all's, it isn't merged with it"
    correct: true
    why: "With the default replace behavior, the higher source's whole dictionary wins; alice and bob are gone on web servers."
  - text: "alice, bob and carol: Ansible merges dictionaries from different files"
    why: "Only if hash_behaviour were changed to merge, which the documentation advises against; by default the dictionary is replaced."
  - text: "alice and bob: all is read last"
    why: "all is the most general group, so it is below every other group, not above it."
```

## Roles: defaults at the bottom, vars near the top

A role has two variable files that look alike and sit at opposite ends of the stack. `defaults/main.yml` is
level 2: "any/all other variable sources will override this". It is where a role says "use this unless you
say otherwise", and it is the right place for anything a user of the role should be able to change.

`vars/main.yml` is level 15, above every `group_vars` and `host_vars` file and above the play's own `vars`.
A value there is the role fixing something it doesn't expect anyone to change. If a role sets a name in
`vars/main.yml` that the inventory also sets, the inventory's value loses on every host, and editing
`host_vars` does nothing. The documentation's footnote adds a detail for defaults: "tasks in each role see
their own role's defaults".

```play
show: Five sheets for one name on web2
say: >-
  A role has two variable files that look alike, and they sit at opposite ends of the stack. Its defaults
  file is level 2, and the documentation says any and all other variable sources will override it. It is
  where a role says: use this, unless you say otherwise. So it is the right place for anything a user of the
  role should be able to change. Its vars file is level 15, above every group vars and host vars file, and
  above the play's own vars. A value there is the role fixing something it doesn't expect anyone to change.
  If a role sets a name in its vars file that the inventory also sets, the inventory's value loses on every
  host. And editing host vars does nothing. One more detail from the documentation: tasks in each role see
  their own role's defaults.
card: [{still: 4}, 1, ~, ~, 4, ~, ~, ~, ~]
mark: [[role defaults, role vars], role defaults, ~, ~, role vars, ~, host_vars/web2, ~, role defaults]
```

```show
title: "The same role, two files, opposite ends"
text: "In the lesson's project the role's vars/main.yml also sets web_port. Watch host_vars/web2 stop working."
simplifies: "Two runs from the five in the project, reduced to the debug task's output."
scene: {type: terminal, host: "root@ctl: /tmp/prec", prompt: "#", from: "throwaway web1/web2 project on the ans-play ctl, ansible-core 2.19.11 (Dec 21)"}
simulate:
  - caption: "With only the role's defaults (level 2), group_vars and host_vars: web2's own file wins with 8081."
    run:
      cmd: ansible-playbook -i inventory.yml site.yml
      out: |
        ok: [web2] => {
            "web_port": 8081
        }
      hl: {'"web_port": 8081': ok}
  - caption: "Add web_port: 80 to the role's vars/main.yml (level 15). It sits above every inventory file, so web2 gets 80, and editing host_vars/web2 changes nothing."
    run:
      cmd: ansible-playbook -i inventory.yml site.yml
      out: |
        ok: [web2] => {
            "web_port": 80
        }
      hl: {'"web_port": 80': warn}
  - caption: "So: defaults/main.yml for what users of the role may change, vars/main.yml only for what the role must fix."
    run:
      hl: {'"web_port": 80': info}
```

```quiz
question: "A role's vars/main.yml sets web_port: 80, and host_vars/web2.yml sets web_port: 8081. What does web2 get?"
choices:
  - text: "80: the role's vars/main.yml is level 15, above every group_vars and host_vars file"
    correct: true
    why: "A value in vars/main.yml is the role fixing something it doesn't expect anyone to change, so editing host_vars does nothing."
  - text: "8081: host_vars is the most specific file, so it always wins"
    why: "host_vars beats a role's defaults/main.yml, which is level 2, but not its vars/main.yml at level 15."
  - text: "Neither: Ansible stops with an error, because two files set the same name"
    why: "Setting one name in several places is what the order is for. The higher level wins, and the role's vars/main.yml at level 15 is higher."
```

## The command line: -u loses, -e wins

Two command-line options look alike and behave opposite. `-u admin` sets the login user, and it is level 1:
the documentation says such values "are not variables", and "if you define the same parameter in a variable
and by another method, the variable overrides the other setting". So an `ansible_user: deploy` in the
inventory wins over the `-u admin` you just typed.

`-e`, extra vars, is level 22. It beats everything, including `set_fact` and role vars, every time: use it
for a one-off override, and remember that a value given with `-e` hides whatever the files say.

```play
show: next
say: >-
  Two command-line options look alike, and behave the opposite way. Dash u admin sets the login user, and it
  is level 1. The documentation says such values are not variables, and if you define the same setting in a
  variable and by another method, the variable wins. So the inventory's variable, ansible user set to deploy,
  wins over the dash u admin you just typed, and Ansible logs in as deploy. Dash e, extra vars, is level 22.
  So dash e ansible user equals admin beats the inventory, and Ansible logs in as admin. Extra vars beat
  everything, including set fact and role vars, every time. Use dash e for a one-off override, and remember
  that a value given with dash e hides whatever the files say.
card: [0, 1, ~, ~, 2, ~, ~, ~]
mark: ["(none)", "-u admin", ~, "USER: deploy", "-e ansible_user=admin", "USER: admin", "(none)", ~]
```

```show
title: "-u admin and -e ansible_user=admin"
text: The inventory says deploy. Watch two ways of asking for admin on the command line.
simplifies: "One host and the login user only, in the same small project. -vvv prints much more; only the line that names the user is kept. The logins themselves fail here (neither user exists on the server), which doesn't change who Ansible tries."
scene: {type: terminal, host: "root@ctl: /tmp/prec", prompt: "#", from: "throwaway web1/web2 project on the ans-play ctl, ansible-core 2.19.11 (Dec 21)"}
simulate:
  - caption: "-u admin is level 1, a command-line value that is not a variable. The inventory's variable ansible_user: deploy overrides it, so Ansible logs in as deploy."
    run:
      cmd: ansible-playbook -i inventory.yml ping.yml -u admin -vvv | grep ESTABLISH
      out: "<192.168.0.21> ESTABLISH SSH CONNECTION FOR USER: deploy"
      hl: {"USER: deploy": warn}
  - caption: "-e ansible_user=admin gives a variable, at level 22, and extra vars always win: Ansible logs in as admin."
    run:
      cmd: ansible-playbook -i inventory.yml ping.yml -e ansible_user=admin -vvv | grep ESTABLISH
      out: "<192.168.0.21> ESTABLISH SSH CONNECTION FOR USER: admin"
      hl: {"USER: admin": ok}
```

```quiz
question: "The inventory sets ansible_user: deploy for all hosts. You run ansible-playbook site.yml -u admin. Which user logs in?"
choices:
  - text: "deploy: -u is a command-line value below every variable, and ansible_user is a variable"
    correct: true
    why: "Command-line options such as -u are level 1, so a variable for the same setting overrides them. -e ansible_user=admin would win."
  - text: "admin: what you type on the command line always wins"
    why: "That is true for -e, extra vars, not for options such as -u, which the documentation says are not variables."
  - text: "Ansible asks which one you meant"
    why: "Precedence picks one silently; nothing asks or warns."
```

## Finding which value a host got

When a host gets a value you didn't expect, guessing at the stack is slow. Ask Ansible instead, from two
sides.

**The inventory side.** `ansible-inventory` displays "the configured inventory as Ansible sees it", without
running a play:

```play
zoom: next
say: >-
  When a host gets a value you didn't expect, guessing at the stack is slow. So ask Ansible instead, from two
  sides. First, the inventory side. The ansible-inventory command displays the inventory as Ansible sees it,
  without running a play. With the host option and a host's name, it shows that host's variables from the
  inventory and the group vars and host vars beside it, merged. With the graph and vars options, it shows the
  group tree, and each group's and host's variables, so you can see which group set what. Add the playbook
  dir option to either, and it also reads the group vars and host vars next to that playbook folder. But it
  can't see anything a play adds: play vars, role defaults and role vars, set fact, or dash e.
mark: ["(none)", ~, ~, ~, "ansible-inventory -i inventory.yml --host web2",
  "ansible-inventory -i inventory.yml --graph --vars", "--playbook-dir <dir> added to either", "(none)"]
```

| Command | Shows |
|---|---|
| `ansible-inventory -i inventory.yml --host web2` | web2's variables from the inventory and the `group_vars` and `host_vars` next to it, merged |
| `ansible-inventory -i inventory.yml --graph --vars` | the group tree, and each group's and host's variables, so you can see which group set what |
| `--playbook-dir <dir>` added to either | also the `group_vars` and `host_vars` next to that playbook folder ("use this as a substitute playbook directory") |

It can't see anything a play adds: play `vars`, role defaults and vars, `set_fact`, or `-e`.

**The play side.** A debug task in the play prints the value the task really got, after every level:

```play
zoom: next
say: >-
  Then the play side. A debug task in the play prints the value the task really got, after every level. Its
  var option takes the variable's name, with no curly braces around it, because the module already wraps it
  in them.
mark: ["(none)", "ansible.builtin.debug:", "var: web_port"]
```

```yaml
- name: Show the web_port web2 really got
  ansible.builtin.debug:
    var: web_port
```

`var` takes the variable's name, with no `{{ }}`: the module documentation says it "already runs in Jinja2
context and has an implicit `{{ }}` wrapping".

Comparing the two narrows the search. If `--host` already shows the wrong value, the cause is in the
inventory side: read `--graph --vars` for the group or host that set it. If `--host` shows the value you
expected but the debug task shows another, something above the inventory covered it: search the play, its
roles' `vars/` and the tasks for the name, and look at the command line for `-e`.

```play
zoom: next
say: >-
  Comparing the two narrows the search. Start with the debug task: what does the play see? Then ask whether
  ansible-inventory, for that host, shows the same value. If it does, the cause is on the inventory side:
  read the graph with its vars, to find the group or host file that set it. If the inventory shows the value
  you expected but the debug task shows another, something above the inventory covered it. Then search the
  play, its roles' vars files and the tasks for the name, and look at the command line for dash e. Either
  way, fix it in one place, and run again.
mark: ["web2 has the wrong value", "debug task: what does the play see?",
  "ansible-inventory --host web2shows the same value?", ["yes", "inventory side: --graph --vars,which group or host file set it"],
  "no", "play side: play vars, role vars,set_fact, include_vars, -e", "fix it in one place, run again"]
```

```mermaid
%%{init: {"flowchart": {"rankSpacing": 16}}}%%
flowchart TD
  A["web2 has the wrong value"] --> B["debug task: what does the play see?"]
  B --> C{"ansible-inventory --host web2<br/>shows the same value?"}
  C -->|yes| D["inventory side: --graph --vars,<br/>which group or host file set it"]
  C -->|no| E["play side: play vars, role vars,<br/>set_fact, include_vars, -e"]
  D --> F["fix it in one place, run again"]
  E --> F
```

```play
show: next
say: >-
  Here is that method on web2, in the same small project. Ansible-inventory, with the host option, merges the
  inventory side, and says 8081, from web2's host file. The debug task in the play prints what the task
  really gets after every level, and it says 80. The answers differ, so the inventory isn't the cause:
  something the play adds covers it. Searching the roles for web port finds it in the role's vars file, at
  level 15, as well as in its defaults. Removing the role's vars file leaves only the default, at level 2, so
  the host file wins again, and both answers say 8081.
card: [0, 1, 2, ~, 3, 4]
mark: ["(none)", '"web_port": 8081', "(none)", ~, "roles/web/vars/main.yml:2:web_port: 80", '"web_port": 8081']
```

```show
title: Two ways to ask about web_port on web2
text: The inventory says one thing and the play another. Step through how the two answers point at the source.
simplifies: "The same small project, with the role's vars/main.yml from the first card in place and no -e. ansible-inventory's answer is shown whole; it has no role values."
scene: {type: terminal, host: "root@ctl: /tmp/prec", prompt: "#", from: "throwaway web1/web2 project on the ans-play ctl, ansible-core 2.19.11 (Dec 21)"}
simulate:
  - caption: "ansible-inventory --host web2 merges the inventory and the group_vars and host_vars beside it: 8081, from host_vars/web2."
    run:
      cmd: ansible-inventory -i inventory.yml --host web2
      out: |
        {
            "ansible_host": "192.168.0.22",
            "ansible_user": "deploy",
            "web_port": 8081
        }
      hl: {'"web_port": 8081': info}
  - caption: "The debug task in the play prints what the task really gets after every level. It says 80."
    run:
      cmd: ansible-playbook -i inventory.yml site.yml
      out: |
        TASK [web : Show the web_port this host really got] ****************************
        ok: [web2] => {
            "web_port": 80
        }
      hl: {'"web_port": 80': warn}
  - caption: "The answers differ, so the inventory isn't the cause: something the play adds covers it. Searching the roles for web_port finds it in vars/main.yml, level 15, as well as in defaults."
    run:
      cmd: grep -rn web_port roles/
      out: |
        roles/web/vars/main.yml:2:web_port: 80
        roles/web/tasks/main.yml:2:- name: Show the web_port this host really got
        roles/web/tasks/main.yml:4:    var: web_port
        roles/web/defaults/main.yml:2:web_port: 80
      hl: {"roles/web/vars/main.yml:2:web_port: 80": warn}
  - caption: "Removing the role's vars/main.yml leaves only the default, at level 2, so host_vars/web2 wins again and both answers say 8081."
    run:
      cmd: rm -r roles/web/vars; ansible-playbook -i inventory.yml site.yml
      out: |
        TASK [web : Show the web_port this host really got] ****************************
        ok: [web2] => {
            "web_port": 8081
        }
      hl: {'"web_port": 8081': ok}
```

```quiz
question: "ansible-inventory --host web2 shows log_level: info, but a debug task in the play prints log_level: debug. Where do you look?"
choices:
  - text: "In what the play adds: play vars, the roles' vars files, set_fact or include_vars tasks, and any -e on the command line"
    correct: true
    why: "ansible-inventory sees only the inventory side; a different value in the play means a source it can't see covered it."
  - text: "In group_vars and host_vars, because one of them must be wrong"
    why: "ansible-inventory already merged those and got info; the value changed after them."
  - text: "Nowhere: ansible-inventory is out of date and the debug output is right"
    why: "Both are right about what they can see; the difference is the clue to which side set the value."
```

## Summary

- One variable can be set in many places, and each host still ends up with exactly one value per name. Ansible's documentation advises defining each variable in one place all the same.
- The order has 22 levels. Its shape is easier to remember: general before specific, written before computed, and extra vars above everything.
- Between groups, a child group beats its parent and the host beats both. Two groups at the same level merge in alphabetical order, so the last name wins unless you set a priority in the inventory source.
- Variable files next to the playbook override their twins next to the inventory. Keeping each variable in one kind of place avoids the confusion.
- A dictionary set twice is replaced, not merged, so the keys that only the lower source had are gone. Use flat names, or combine the dictionaries on purpose.
- A role's defaults lose to every other variable source, while its vars file beats the group files, the host files and the play's own variables.
- The user option on the command line loses to an inventory variable, but extra vars always win.
- To find a value's source, compare what the inventory gives the host with what a debug task in the play prints. If they differ, something above the inventory set it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Inventory source | where Ansible reads its hosts and groups: a file, or a program that prints them | Concepts for this lesson |
| Group and host variable files | files named after a group or a host that hold its variables | Concepts for this lesson |
| Fact | something Ansible found out about a host, gathered at the start of a play | Concepts for this lesson |
| Merge and flatten | what Ansible does before a play so that each host has one value per name | Concepts for this lesson |
| Precedence | the order, from least to greatest, that decides which source's value is used | The whole order |
| Group priority | a number, 1 by default, that makes a group merge later than others at its level when it is larger | Inside the inventory: parents, children and two groups at once |
| Hash behavior | the setting that decides whether a dictionary set twice is replaced (the default) or merged | Dictionaries are replaced, not merged |
| Role defaults | a role's lowest-level values, meant to be overridden | Roles: defaults at the bottom, vars near the top |
| Role vars | values a role fixes and doesn't expect anyone to change | Roles: defaults at the bottom, vars near the top |
| Extra vars | variables given on the command line, which beat every other source | The command line: -u loses, -e wins |
| Debug task | a task that prints the value a host really got, after every level | Finding which value a host got |

## Check your understanding

1. `roles/web/defaults/main.yml` sets `web_port: 80` and the play has `vars: {web_port: 8000}`. What does each
   host get, and what would `host_vars/web1.yml` with `web_port: 8081` change?

   <details class="deeper"><summary>Answer</summary>

   Every host gets 8000: play vars (level 12) beat role defaults (2). A `host_vars` file (level 9) is below
   play vars, so it changes nothing for web1 while the play sets the name.

   </details>

2. web3 is in `berlin` and `webservers`, both under `all`, and both set `timezone`. Which wins, and how do you
   make `berlin` win without renaming anything?

   <details class="deeper"><summary>Answer</summary>

   `webservers`, which is merged after `berlin` in alphabetical order. Set `ansible_group_priority` higher than
   1 on `berlin` in the inventory source (not in `group_vars`).

   </details>

3. Why can a key you set in `group_vars` be missing on one host, although that host is in the group?

   <details class="deeper"><summary>Answer</summary>

   A higher source, such as that host's `host_vars`, sets the same dictionary name. By default the whole
   dictionary is replaced, so only the keys in the higher one are left.

   </details>

4. What can `ansible-inventory --host` not tell you about a variable?

   <details class="deeper"><summary>Answer</summary>

   Anything a play adds: play vars, role defaults and role vars, block and task vars, `set_fact`, registered
   results, `include_vars` and extra vars. A debug task in the play shows the final value.

   </details>

## Where you'll see this

- `ans-play-linux-hosts`: values in `group_vars` for two Linux servers, with no `host_vars`, because both
  servers get the same ones.
- `ans-play-vault`: secrets in a `vault` file next to a readable `vars` file in a group's folder.
- `ans-play-testing`: assert tasks that check the values a host got.
- `ans-troubleshooting`: a ticket where a value doesn't arrive where it should.
- `auto-iac-templates` and `auto-iac-roles`: the same rules on FRR routers.

## Reference

- [Using variables: where should I put a variable?, and tips on where to set variables](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_variables.html#variable-precedence-where-should-i-put-a-variable): "define each variable in one place", agreed team guidelines, choosing by how often a value is overridden, defaults in roles, the all group, a host's own file for one different time server, role parameters "for maximum clarity, flexibility, and visibility" (the big picture).
- [Using variables: understanding variable precedence](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_variables.html#understanding-variable-precedence): the 22 levels from least to greatest, command-line values "are not variables", extra vars "always win precedence", "within any section, redefining a var overrides the previous instance", "if multiple groups have the same variable, the last one loaded wins", a variable overrides the same parameter set another way, child groups override parents and host variables override group variables, tasks see their own role's defaults (Introduction; the whole order; the command line).
- [How to build your inventory: how variables are merged](https://docs.ansible.com/ansible/latest/inventory_guide/intro_inventory.html): `all` and `ungrouped`, a host in several groups, "merges and flattens variables to the specific host", all, parent, child, host from lowest to highest, alphabetical merging at the same level, `ansible_group_priority` (default 1, larger merges later, only in an inventory source), `group_vars` and `host_vars` next to the inventory or the playbook and the playbook's overriding (inside the inventory; next to the inventory or the playbook).
- [Ansible configuration settings: DEFAULT_HASH_BEHAVIOUR](https://docs.ansible.com/ansible/latest/reference_appendices/config.html): `replace` (the default) against `merge`, the warning that changing it is fragile and nonportable, "new projects should avoid 'merge'" (dictionaries).
- [ansible.builtin.combine filter](https://docs.ansible.com/ansible/latest/collections/ansible/builtin/combine_filter.html): merging dictionaries, `recursive` (default false), `list_merge` (default replace) (dictionaries).
- [Roles: role directory structure](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_reuse_roles.html): `defaults/main.yml` "very low precedence", "any/all other variable sources will override this"; `vars/main.yml` "high precedence variables" (roles).
- [ansible-inventory](https://docs.ansible.com/ansible/latest/cli/ansible-inventory.html): "display or dump the configured inventory as Ansible sees it", `--host`, `--graph`, `--vars`, `--playbook-dir` (finding the value).
- [ansible.builtin.debug](https://docs.ansible.com/ansible/latest/collections/ansible/builtin/debug_module.html): `var` and its implicit `{{ }}` wrapping, `msg`, `verbosity` (finding the value).
