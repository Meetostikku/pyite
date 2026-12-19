# Where a variable's value comes from: Ansible's precedence

## Before you start

- `ans-primer`: what a play, a task, a role and the inventory are, and a short version of this lesson.
- `auto-iac-templates` and `auto-iac-roles` (Networking course, recommended): `group_vars`, `host_vars` and role
  defaults in use on FRRouting (FRR) routers. This lesson doesn't need them, but it builds on what they showed.

## The big picture

Setting one variable in several places is normal, and it is good design. A role ships a sensible default. The
team sets the value most servers need in a group file. One server is different, so its own file says so. And
on the day of an emergency change, someone types the value on the command line. Four places, one name, and
each host needs exactly one value.

Think of a stack of transparent sheets on a light table. Ansible lays every source down in a fixed order, the
weakest at the bottom, and for each host you read the value on the top sheet that has one. The order never
changes and nothing warns you when a higher sheet covers yours. The usual surprise isn't a wrong rule: it is a
sheet you didn't know was in the stack.

This lesson goes through the stack from the bottom, then gives a method for finding which sheet a value came
from. The troubleshooting lab, `ans-troubleshooting`, expects you to use it.

```mermaid
flowchart BT
  A["command-line options (-u): not variables"] --> B["role defaults"]
  B --> C["inventory: group_vars, then host_vars"]
  C --> D["facts"]
  D --> E["play vars"]
  E --> F["role vars, block and task vars"]
  F --> G["set_fact and registered results"]
  G --> H["extra vars (-e): always win"]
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

## The whole order

Ansible's documentation gives "the order of precedence from least to greatest (the last listed variables
override all other variables)". Here it is, grouped, with where you would write each one:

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

```show
title: Five sheets for one name on web2
text: "Step through every place a project sets web_port, from the bottom of the stack up, and watch web2's value."
simplifies: One variable and one host; each step adds one source, in the order of the precedence list.
stage:
  nodes:
    def: {at: [60, 30], icon: "📄", label: role defaults}
    grp: {at: [60, 120], icon: "📄", label: group_vars/webservers}
    hst: {at: [60, 210], icon: "📄", label: host_vars/web2}
    rv: {at: [60, 300], icon: "📄", label: role vars}
    web2: {at: [520, 165], kind: server, label: web2}
  links: [def-web2, grp-web2, hst-web2, rv-web2]
tables:
  "web_port on web2":
    columns: [source, level, sets, web2 gets]
    rows: []
simulate:
  - caption: The role's defaults say web_port is 80. Nothing else sets it yet, so web2 gets 80.
    send: [{from: def, to: web2, label: "web_port: 80", color: "#1c7ed6"}]
    ports: {web2:def: {text: "80", tone: info}}
    tables: {"web_port on web2": {set: [[role defaults, "2", "80", "80"]]}}
  - caption: The webservers group file sets 8080. Group variables sit above role defaults, so web2 now gets 8080.
    send: [{from: grp, to: web2, label: "web_port: 8080", color: "#1c7ed6"}]
    ports: {web2:def: null, web2:grp: {text: "8080", tone: info}}
    tables: {"web_port on web2": {set: [[group_vars/webservers, "6", "8080", "8080"]]}}
  - caption: web2's own file sets 8081. Host variables override group variables, so web2 gets 8081; web1, with no host file, keeps 8080.
    send: [{from: hst, to: web2, label: "web_port: 8081", color: "#1c7ed6"}]
    ports: {web2:grp: null, web2:hst: {text: "8081", tone: ok}}
    tables: {"web_port on web2": {set: [[host_vars/web2, "9", "8081", "8081"]]}}
  - caption: "The role's vars/main.yml also sets web_port: 80. Role vars sit at level 15, above every inventory file, so web2 gets 80 again, and host_vars/web2 now seems to do nothing."
    send: [{from: rv, to: web2, label: "web_port: 80", color: "#c92a2a"}]
    ports: {web2:hst: {text: "8081 (covered)", tone: muted}, web2:rv: {text: "80", tone: warn}}
    tables: {"web_port on web2": {set: [[role vars, "15", "80", "80"]]}}
  - caption: "Run with -e web_port=9000 and extra vars win over everything: 9000. Take away the -e, and the role's vars still cover the host file."
    ports: {web2:rv: {text: "9000 (-e)", tone: ok}}
    tables: {"web_port on web2": {set: [["-e on the command line", "22", "9000", "9000"]]}}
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

Two groups at the same level have no parent and child to decide between them. Then "Ansible merges groups at
the same parent/child level in alphabetical order", and "variables from the last group that Ansible loads
overwrite variables from the previous groups". `paris` comes before `webservers` in the alphabet, so if both
set `ntp_server`, web2 gets the `webservers` value. Rename the site group `zurich`, and the answer changes.
Nothing about the data changed, only a name.

To decide it on purpose, set `ansible_group_priority` on a group. It "defaults to `1`", and "the larger the
number, the later Ansible merges the group, giving it higher priority". One catch: you can set it "only in an
inventory source, not in `group_vars/`".

```show
title: web2 is in two groups that disagree
text: "paris and webservers both set ntp_server. Watch the merge order decide, then ansible_group_priority."
simplifies: Two groups at the same level and one variable; the all group sets nothing here.
stage:
  nodes:
    paris: {at: [60, 50], icon: "📍", label: "group paris"}
    webs: {at: [60, 250], icon: "🗂", label: "group webservers"}
    web2: {at: [500, 150], kind: server, label: web2}
  links: [paris-web2, webs-web2]
tables:
  "merge order for web2":
    columns: [order, group, ntp_server]
    rows: []
simulate:
  - caption: "Both groups are children of all and of nothing else, so they are at the same level. Ansible merges them in alphabetical order: paris first."
    send: [{from: paris, to: web2, label: "ntp1.paris", color: "#1c7ed6"}]
    ports: {web2:paris: {text: ntp1.paris, tone: info}}
    tables: {"merge order for web2": {set: [["1", paris, ntp1.paris]]}}
  - caption: webservers is merged next and overwrites the value. web2 gets the webservers group's server.
    send: [{from: webs, to: web2, label: "ntp.corp", color: "#1c7ed6"}]
    ports: {web2:paris: {text: overwritten, tone: muted}, web2:webs: {text: ntp.corp, tone: ok}}
    tables: {"merge order for web2": {set: [["2", webservers, ntp.corp]]}}
  - caption: "The team wants the site to win. In the inventory file, paris gets ansible_group_priority: 10. webservers keeps the default, 1."
    ports: {web2:paris: {text: priority 10, tone: info}, web2:webs: {text: priority 1, tone: info}}
    tables: {"merge order for web2": {set: [["1", webservers, ntp.corp], ["2", paris, ntp1.paris]]}}
  - caption: The larger number is merged later, so paris now overwrites webservers. web2 gets ntp1.paris, whatever the groups are called.
    send: [{from: paris, to: web2, label: "ntp1.paris", color: "#2b8a3e"}]
    ports: {web2:paris: {text: ntp1.paris, tone: ok}, web2:webs: {text: overwritten, tone: muted}}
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

## Dictionaries are replaced, not merged

Variables can be dictionaries, a group of named values under one name (`py-primer` explains the shape). Say
the group file sets the SSH server's settings:

```yaml
# group_vars/webservers.yml
sshd:
  port: 22
  permit_root_login: "no"
```

and web2's file changes only the port:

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

```show
title: "The sshd dictionary on web1 and web2"
text: Step through what each host ends up with when host_vars sets part of a dictionary.
simplifies: One dictionary with two keys; web1 has no host file.
stage:
  nodes:
    grp: {at: [60, 60], icon: "📄", label: group_vars/webservers}
    hst: {at: [60, 240], icon: "📄", label: host_vars/web2}
    web1: {at: [500, 60], kind: server, label: web1}
    web2: {at: [500, 240], kind: server, label: web2}
  links: [grp-web1, grp-web2, hst-web2]
tables:
  "sshd as each host sees it":
    columns: [host, port, permit_root_login]
    rows: []
simulate:
  - caption: The group file gives both servers the whole dictionary, with port 22 and root login off.
    send: [{from: grp, to: web1, label: "sshd: 2 keys", color: "#1c7ed6"}, {from: grp, to: web2, label: "sshd: 2 keys", color: "#1c7ed6"}]
    tables: {"sshd as each host sees it": {set: [[web1, "22", '"no"'], [web2, "22", '"no"']]}}
  - caption: "web2's host file sets sshd again, with only port. Host variables win, and the default behaviour is replace: the whole dictionary is swapped, not one key."
    send: [{from: hst, to: web2, label: "sshd: 1 key", color: "#c92a2a"}]
    ports: {web2:hst: {text: replaced, tone: warn}}
    tables: {"sshd as each host sees it": {set: [[web2, "2222", "(not set)"]]}}
  - caption: "A template that writes PermitRootLogin from sshd.permit_root_login fails on web2, or writes nothing, while web1 is fine. The group's setting quietly didn't reach web2."
    ports: {web2:grp: {text: key lost, tone: bad}}
  - caption: "With flat names (sshd_port in host_vars, sshd_permit_root_login in group_vars) each name is its own variable, and web2 keeps both."
    ports: {web2:hst: {text: sshd_port 2222, tone: ok}, web2:grp: {text: root login no, tone: ok}}
    tables: {"sshd as each host sees it": {set: [[web2, "2222", '"no"']]}}
```

```quiz
question: "group_vars/all.yml sets users: {alice: admin, bob: dev}, and group_vars/webservers.yml sets users: {carol: dev}. Who is in users on a web server?"
choices:
  - text: "Only carol: the group's dictionary replaces all's, it isn't merged with it"
    correct: true
    why: "With the default replace behaviour, the higher source's whole dictionary wins; alice and bob are gone on web servers."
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

## The command line: -u loses, -e wins

Two command-line options look alike and behave opposite. `-u admin` sets the login user, and it is level 1:
the documentation says such values "are not variables", and "if you define the same parameter in a variable
and by another method, the variable overrides the other setting". So an `ansible_user: deploy` in the
inventory wins over the `-u admin` you just typed.

`-e`, extra vars, is level 22. It beats everything, including `set_fact` and role vars, every time: use it
for a one-off override, and remember that a value given with `-e` hides whatever the files say.

```show
title: "-u admin and -e ansible_user=admin"
text: The inventory says deploy. Watch two ways of asking for admin on the command line.
simplifies: One host and the login user only; the SSH login itself is one arrow.
stage:
  nodes:
    cmd: {at: [60, 60], icon: "⌨", label: command line}
    inv: {at: [60, 240], icon: "🗂", label: "inventory: ansible_user"}
    web1: {at: [500, 150], kind: server, label: web1}
  links: [cmd-web1, inv-web1]
tables:
  "who logs in to web1":
    columns: [run, command line, inventory, logs in as]
    rows: []
simulate:
  - caption: "ansible-playbook site.yml -u admin. The -u option is level 1, a command-line value that is not a variable."
    send: [{from: cmd, to: web1, label: "-u admin", color: "#1c7ed6"}]
    ports: {web1:cmd: {text: level 1, tone: muted}}
  - caption: "The inventory sets the variable ansible_user: deploy, which overrides the same setting given another way. Ansible logs in as deploy."
    send: [{from: inv, to: web1, label: "ansible_user: deploy", color: "#2b8a3e"}]
    ports: {web1:inv: {text: wins, tone: ok}}
    tables: {"who logs in to web1": {set: [["-u admin", admin, deploy, deploy]]}}
  - caption: "ansible-playbook site.yml -e ansible_user=admin. Now the command line gives a variable, at level 22, and extra vars always win: Ansible logs in as admin."
    send: [{from: cmd, to: web1, label: "-e ansible_user=admin", color: "#2b8a3e"}]
    ports: {web1:cmd: {text: level 22, tone: ok}, web1:inv: {text: covered, tone: muted}}
    tables: {"who logs in to web1": {set: [["-e ansible_user=admin", admin, deploy, admin]]}}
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

| Command | Shows |
|---|---|
| `ansible-inventory -i inventory.yml --host web2` | web2's variables from the inventory and the `group_vars` and `host_vars` next to it, merged |
| `ansible-inventory -i inventory.yml --graph --vars` | the group tree, and each group's and host's variables, so you can see which group set what |
| `--playbook-dir <dir>` added to either | also the `group_vars` and `host_vars` next to that playbook folder ("use this as a substitute playbook directory") |

It can't see anything a play adds: play `vars`, role defaults and vars, `set_fact`, or `-e`.

**The play side.** A debug task in the play prints the value the task really got, after every level:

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

```mermaid
flowchart TD
  A["web2 has the wrong value"] --> B["debug task: what does the play see?"]
  B --> C{"ansible-inventory --host web2<br/>shows the same value?"}
  C -->|yes| D["inventory side: --graph --vars,<br/>which group or host file set it"]
  C -->|no| E["play side: play vars, role vars,<br/>set_fact, include_vars, -e"]
  D --> F["fix it in one place, run again"]
  E --> F
```

```show
title: Two ways to ask about web_port on web2
text: The inventory says one thing and the play another. Step through how the two answers point at the source.
simplifies: One variable; the role's vars file from the first card sets web_port, and the inventory's files are unchanged.
stage:
  nodes:
    you: {at: [60, 150], icon: "👤", label: you}
    inv: {at: [380, 50], icon: "🗂", label: ansible-inventory}
    play: {at: [380, 250], icon: "📋", label: "play: debug task"}
    role: {at: [720, 250], icon: "📄", label: role vars/main.yml}
  links: [you-inv, you-play, play-role]
tables:
  "web_port on web2":
    columns: [asked with, answer]
    rows: []
simulate:
  - caption: "ansible-inventory --host web2 merges the inventory and the group_vars and host_vars beside it: 8081, from host_vars/web2."
    send: [{from: you, to: inv, label: "--host web2", color: "#1c7ed6"}, {from: inv, to: you, label: "web_port: 8081", color: "#c2255c", at: 0.6}]
    tables: {"web_port on web2": {set: [["ansible-inventory --host", "8081"]]}}
  - caption: The debug task in the play prints what the task really gets after every level. It says 80.
    send: [{from: you, to: play, label: "run with debug", color: "#1c7ed6"}, {from: play, to: you, label: "web_port: 80", color: "#c2255c", at: 0.6}]
    tables: {"web_port on web2": {set: [["debug in the play", "80"]]}}
  - caption: "The answers differ, so the inventory isn't the cause: something the play adds covers it. Searching the play and its roles for web_port finds it in a role's vars/main.yml, level 15."
    send: [{from: play, to: role, label: "grep web_port", color: "#e8590c"}]
    ports: {play:role: {text: "level 15", tone: warn}}
  - caption: "Moving the value to the role's defaults/main.yml puts it at level 2, so host_vars/web2 wins again and both answers say 8081."
    ports: {play:role: {text: now a default, tone: ok}}
    tables: {"web_port on web2": {set: [["debug in the play", "8081"]]}}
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

- `ans-play-linux-hosts`: `group_vars` and `host_vars` for two Linux servers, and role defaults.
- `ans-play-vault`: secrets in a `vault` file next to a readable `vars` file in a group's folder.
- `ans-play-testing`: assert tasks that check the values a host got.
- `ans-troubleshooting`: a ticket where a value doesn't arrive where it should.
- `auto-iac-templates` and `auto-iac-roles`: the same rules on FRR routers.

## Reference

- [Using variables: understanding variable precedence](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_variables.html#understanding-variable-precedence): the 22 levels from least to greatest, command-line values "are not variables", extra vars "always win precedence", "within any section, redefining a var overrides the previous instance", "if multiple groups have the same variable, the last one loaded wins", a variable overrides the same parameter set another way, child groups override parents and host variables override group variables, tasks see their own role's defaults (the whole order; the command line).
- [How to build your inventory: how variables are merged](https://docs.ansible.com/ansible/latest/inventory_guide/intro_inventory.html): `all` and `ungrouped`, a host in several groups, "merges and flattens variables to the specific host", all, parent, child, host from lowest to highest, alphabetical merging at the same level, `ansible_group_priority` (default 1, larger merges later, only in an inventory source), `group_vars` and `host_vars` next to the inventory or the playbook and the playbook's overriding (inside the inventory; next to the inventory or the playbook).
- [Ansible configuration settings: DEFAULT_HASH_BEHAVIOUR](https://docs.ansible.com/ansible/latest/reference_appendices/config.html): `replace` (the default) against `merge`, the warning that changing it is fragile and nonportable, "new projects should avoid 'merge'" (dictionaries).
- [ansible.builtin.combine filter](https://docs.ansible.com/ansible/latest/collections/ansible/builtin/combine_filter.html): merging dictionaries, `recursive` (default false), `list_merge` (default replace) (dictionaries).
- [Roles: role directory structure](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_reuse_roles.html): `defaults/main.yml` "very low precedence", "any/all other variable sources will override this"; `vars/main.yml` "high precedence variables" (roles).
- [ansible-inventory](https://docs.ansible.com/ansible/latest/cli/ansible-inventory.html): "display or dump the configured inventory as Ansible sees it", `--host`, `--graph`, `--vars`, `--playbook-dir` (finding the value).
- [ansible.builtin.debug](https://docs.ansible.com/ansible/latest/collections/ansible/builtin/debug_module.html): `var` and its implicit `{{ }}` wrapping, `msg`, `verbosity` (finding the value).
