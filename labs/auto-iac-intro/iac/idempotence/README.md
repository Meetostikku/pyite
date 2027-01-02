# Idempotence, check mode, handlers and drift

## Introduction

**Where this lab starts.** The reading `auto-iac-primer` tells this module's story: a description of how a
system should end up, which a tool can apply again and again. In `auto-iac-templates` you wrote the first
playbook, which renders each router's configuration and pushes it. This lab is about running it a second
time, and every time after that.

**The problem this lab solves.** A playbook is not run once. It runs after every merge and every night, so it
must touch only what is wrong, and say so. If it reports a change on every run, nobody can tell a real
change from noise. And a tool that compares only its own files misses the router someone changed by hand.
Three ideas fix this: idempotence (a second run changes nothing), a dry run that shows a change before
making it, and a drift check that looks at what the router really runs.

**Where the word came from.** The American mathematician Benjamin Peirce named the idempotent in his 1870
*Linear Associative Algebra*, as an element of an algebra that stays the same when raised to a power
([Stanford Encyclopedia of Philosophy: Benjamin Peirce](https://plato.stanford.edu/archives/sum2013/entries/peirce-benjamin/)).
Peirce wrote that an expression that "gives itself as the result" when raised to a square or higher power
"may be called idempotent" ([MacTutor, Earliest Known Uses of Some of the Words of Mathematics](https://mathshistory.st-andrews.ac.uk/Miller/mathword/i/)).

**Where this lab fits.** It is the third of the seven labs of the `auto-iac` series, in the module "Ansible
and OpenTofu, first steps". It follows `auto-iac-templates`, and `auto-iac-roles` comes next: it packages
the playbook as a role driven by one source of truth.

## Before you start

- `auto-iac-templates`: `group_vars`, `host_vars`, the `frr.conf.j2` template and `site.yml`, which pushes it and runs `frr-reload.py`.

From that lab you need three things: how a play runs its tasks on every router, how to read the recap at the end of a run, and how a unified diff marks removed and added lines.

## Scenario

`site.yml` configures all three routers, but it reports a change on every run, even when nothing changed. Nobody can tell a real change from noise, and every run reloads FRRouting (FRR) on every router. In this lab you make the playbook honest and preview a change before making it. Then you close the gap that matters most in operations: a router someone edited by hand.

| Node | Loopback (`lo`) | `eth2` | `eth3` | Management (`eth1`) |
|---|---|---|---|---|
| `r1` | `10.255.0.1/32` | `10.0.1.0/31` → `r2` | `10.0.3.0/31` → `r3` | `192.168.0.1` |
| `r2` | `10.255.0.2/32` | `10.0.1.1/31` → `r1` | `10.0.2.0/31` → `r3` | `192.168.0.2` |
| `r3` | `10.255.0.3/32` | `10.0.2.1/31` → `r2` | `10.0.3.1/31` → `r1` | `192.168.0.3` |
| `controller` | — | — | — | `192.168.0.10` |

## Concepts for this lab

### Idempotence

An operation is **idempotent** if doing it twice leaves things the same as doing it once. "Set the description of `eth2` to `to-r1`" is idempotent; "append `-old` to the description" is not. Configuration management depends on it: you run the same playbook again and again (after every merge, every night), and it must touch only what is wrong.

The word comes from algebra and is much older than computing (see the Introduction). Ansible's introduction makes the promise in operational terms: "When the system is in the state your playbook describes, Ansible does not change anything, even if the playbook runs multiple times" ([Introduction to Ansible](https://docs.ansible.com/ansible/latest/getting_started/introduction.html)).

It buys trust in a repeated run, at the cost of every module reading the current state first; the rest of this lab is about where that reading is missing or wrong.

Ansible modules are written to be idempotent and to say so. Each one first looks at the current state, changes it only if it differs from what you asked for, and reports `changed` only then. The `template` module compares checksums before it copies. That's why the second run of `render.yml` in lab 2 said `changed=0`, and why `changed` is worth reading: it is the list of things that were actually wrong.

The `command` module can't know what a program does, so it always reports `changed` (unless you say otherwise with `changed_when`). A playbook with a bare `command` in it is never quiet. That is fine for a one-off, and wrong for something you run every hour.

### Handlers

A **handler** is a task that runs only when another task **notifies** it, and only if that task reported `changed`. Handlers run once, at the end of the play, however many tasks notified them. That is exactly the shape of "reload the service if its configuration file changed":

```mermaid
flowchart TD
  T["template: frr.conf"] -->|changed| N["notify: reload frr"]
  T -->|ok, same content| S["nothing to do"]
  N --> H["end of play:<br/>handler runs once"]
```

<details class="deeper"><summary>Going deeper: handler rules that bite in production</summary>

Handlers look simple, and four rules from Ansible's documentation explain most surprises:

- **They run at the end of the play**, not right after the task that notified them. A play that
  must reload before a later step uses `- meta: flush_handlers` to run pending handlers there.
- **They run in the order they are listed under `handlers:`**, not in the order they were
  notified.
- **Notifying by name must match exactly.** `notify: reload frr` finds the handler named
  `reload frr`; a handler can also `listen:` to a topic, so several handlers react to one
  notification.
- **A failure cancels them for that host.** If a later task fails on `r2`, the handlers `r2`
  had queued do not run, unless the play sets `force_handlers: true` (or `--force-handlers` is
  given). The file on `r2` is then new while FRR still runs the old configuration, and on the next
  run the template task says `ok` and notifies nobody.

That last rule is one more reason the drift check in Task 2 matters: it compares the router with the
file on every run, so a reload lost to a failed run is found and done the next time.

</details>

### Check mode and diff mode

`--check` runs a playbook as a **dry run**: each module works out what it *would* change and reports it, but doesn't change anything. `--diff` prints, for modules that support it (`template`, `copy`, `lineinfile`), the before-and-after of each file as a unified diff. Together they are the "show me the change first" step that every change request needs.

Two details matter. A `command` task is **skipped** in check mode, because Ansible can't run a program halfway. A task marked `check_mode: false` runs anyway. That is right only for tasks that just read. And a handler notified in check mode is skipped too, so a dry run never reloads anything.

### Drift: the file is not the router

**Drift** is the difference between what the code says and what the device runs. In lab 2's design, Ansible's idempotence check looks at the *file* in `/etc/frr/intended/`. If someone changes the router through `vtysh`, the file is untouched, the template task says `ok`, and Ansible reports a clean run while the router runs something else. The check has to look at the running configuration itself.

`frr-reload.py --test <file>` does exactly that. It compares the file with `show running-config` and prints the **Lines To Delete** and **Lines To Add** that a reload would send. When they match, it prints nothing at all. It changes nothing, so it is safe to run in check mode.

## Part 1 — A playbook that only reports real changes

### Why "changed" every time is a problem

Run `site.yml` from lab 2 twice in a row: the second recap shows `changed=1` on every router, from the reload task, even though nothing is different. Picture a nightly run across 300 routers. The report says 300 changes every night, so nobody reads it. The one night someone really did change a router, that change is lost in the noise. Every run also reloads FRR on every router for no reason.

```show
title: A quiet run sends only reads
text: "Live: Secure Shell (SSH) on controller's management port. After Task 1, a run with nothing to change copies nothing and reloads nothing; only the checksum comparisons cross the wire."
live:
  link: controller:eth1
  filter: tcp port 22
  label: "SSH (Ansible)"
  color: "#1c7ed6"
simulate:
  - caption: "template compares the checksum of the rendered file with the file on the router: same content, so ok, and no notify."
    send:
      - {path: [controller, sw1, r1], label: "checksum?", color: "#1c7ed6"}
      - {path: [r1, sw1, controller], label: "same: ok", color: "#2b8a3e"}
  - caption: "No task changed, so the handler never runs: no reload."
    ports: {r1:eth1: {text: "changed=0", tone: ok}}
```

```show
title: The quiet run, task by task
text: "The same run as a grid: one row per router, one column per step of the play. Step through it."
simplifies: "One task and the handler; the SSH sessions and the checksum exchange are left out."
scene:
  type: lanes
  from: "auto-iac-idempotence, ansible-playbook site.yml after Task 1 (output below)"
  lanes: [r1, r2, r3]
  slots: [{tmpl: template task}, {reload: "reload (handler)"}, {recap: "summary (PLAY RECAP)"}]
simulate:
  - caption: "The template task renders each router's file and compares it with the one on the router. All three match: ok."
    pins: {now: tmpl}
    mark: {r1.tmpl: {text: ok, tone: ok}, r2.tmpl: {text: ok, tone: ok}, r3.tmpl: {text: ok, tone: ok}}
  - caption: "No task reported changed, so nothing asked for the reload step (the handler reload frr). It doesn't run, and the output has no RUNNING HANDLER line."
    pins: {now: reload}
    mark: {r1.reload: muted, r2.reload: muted, r3.reload: muted}
  - caption: "The summary (PLAY RECAP) counts one ok task per router and no change. No router was reloaded."
    pins: {now: recap}
    mark: {r1.recap: {text: ok=1 changed=0, tone: ok}, r2.recap: {text: ok=1 changed=0, tone: ok}, r3.recap: {text: ok=1 changed=0, tone: ok}}
```

**Predict.** The card shows a quiet run: `changed=0` and no reload. Suppose you then change the data for `r1` only. On the next run, how many reloads happen, and on which routers?

**Task 1.** Replace the reload task in `/root/iac/ansible/site.yml` with a handler that the template task notifies, then run the playbook:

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
      notify: reload frr

  handlers:
    - name: reload frr
      ansible.builtin.command: /usr/lib/frr/frr-reload.py --reload {{ frr_intended }}
```

```bash on:controller
cd /root/iac/ansible
ansible-playbook site.yml
```

```text
PLAY [Configure the routers from their variables] ******************************

TASK [Put the rendered configuration on the router] ****************************
ok: [r2]
ok: [r1]
ok: [r3]

PLAY RECAP *********************************************************************
r1                         : ok=1    changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
r2                         : ok=1    changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
r3                         : ok=1    changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

### What if you change something? Preview it first

Make a real change in the data, lowering the syslog level for every router, and preview it on `r1` only:

```bash on:controller
sed -i 's/^log_level: informational/log_level: warnings/' group_vars/routers.yml
ansible-playbook site.yml --check --diff -l r1
```

```text
TASK [Put the rendered configuration on the router] ****************************
--- before: /etc/frr/intended/frr.conf
+++ after: /root/.ansible/tmp/ansible-local-8189alv2ar8/tmpiduot8te/frr.conf.j2
@@ -1,7 +1,7 @@
 ! Ansible managed
 frr defaults traditional
 hostname r1
-log syslog informational
+log syslog warnings
 service integrated-vtysh-config
 !
 interface eth2

changed: [r1]

RUNNING HANDLER [reload frr] ***************************************************
skipping: [r1]

PLAY RECAP *********************************************************************
r1                         : ok=1    changed=1    unreachable=0    failed=0    skipped=1    rescued=0    ignored=0
```

The diff is against the file on `r1` (`before: /etc/frr/intended/frr.conf`), the template task says it *would* change, and the handler is listed but skipped. `show running-config` on `r1` still says `log syslog informational`. Put the value back before you go on: `sed -i 's/^log_level: warnings/log_level: informational/' group_vars/routers.yml`.

### What happened

The template task reported `ok` because the rendered file matched the one on each router, so it notified nobody and the handler never ran: `changed=0`, no reload. When the data really changed, the same task reported `changed` and, in a real run, would have triggered exactly one reload per changed router. `changed` now means something, and `--check --diff` lets a reviewer read the exact lines a change will alter before anyone approves it.

```quiz
question: "With the reload in a handler, what happens on a run where every rendered file matches the router's?"
choices:
  - text: "The template task reports ok, notifies nobody, and the handler never runs"
    correct: true
    why: "Handlers run only when a task that notifies them reports changed."
  - text: "The handler runs once anyway at the end of the play"
    why: "A handler with no notification is skipped."
  - text: "The template task reports changed because it copied the file"
    why: "It compares contents first and copies nothing when they match."
```

```quiz
question: "What does ansible-playbook --check --diff give a reviewer?"
choices:
  - text: "The exact lines each change would alter, without touching any router"
    correct: true
    why: "Check mode predicts changes, and diff shows them line by line."
  - text: "A copy of every router's running configuration"
    why: "It shows the differences, not whole configurations."
  - text: "A run that applies changes but skips handlers"
    why: "Check mode applies nothing at all."
```

## Part 2 — Seeing a router someone changed by hand

### Idempotent, and blind

The playbook is now idempotent with respect to the *file*. Play the on-call engineer at 3 a.m. and change `r2` by hand, as people do: a new description, and an extra loopback address.

```on:r2
configure terminal
interface eth2
 description 3am-hotfix
exit
interface lo
 ip address 10.255.99.2/32
end
```

Now ask the playbook what it would change:

```bash on:controller
ansible-playbook site.yml --check --diff
```

```text
TASK [Put the rendered configuration on the router] ****************************
ok: [r2]
ok: [r1]
ok: [r3]

PLAY RECAP *********************************************************************
r1                         : ok=1    changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
r2                         : ok=1    changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
r3                         : ok=1    changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

Nothing: the file on `r2` is still exactly what the template renders, so as far as Ansible can see, `r2` is fine. It isn't.

```mermaid
flowchart LR
  CODE["host_vars + template"] -->|"compared by template task"| FILE["/etc/frr/intended/frr.conf"]
  FILE -.->|"not compared"| RUN["r2 running config<br/>(3am-hotfix)"]
```

```show
title: Check mode finds the hand edit on r2
text: "The runs of Task 2, next to a grid of each router's tasks. Step through it."
simplifies: "Output trimmed to the task results and the recap; the drift lines themselves are left out (they are in the output below)."
scene:
  - {type: terminal, host: "root@controller: /root/iac/ansible", prompt: "#", from: "auto-iac-idempotence, Task 2 runs (output below)"}
  - type: lanes
    lanes: [r1, r2, r3]
    slots: [{tmpl: template task}, {drift: drift check}, {show: Show the drift}, {reload: "reload (handler)"}]
simulate:
  - caption: "Before Task 2, the dry run compares only the file. The file on r2 wasn't touched, so all three say ok: the hand edit is invisible."
    run:
      cmd: ansible-playbook site.yml --check --diff
      out: |
        TASK [Put the rendered configuration on the router] ****
        ok: [r2]
        ok: [r1]
        ok: [r3]
        r2   : ok=1    changed=0    unreachable=0    failed=0    skipped=0
      hl: {"changed=0": warn}
    pins: {now: tmpl}
    mark: {r1.tmpl: {text: ok, tone: ok}, r2.tmpl: {text: ok, tone: ok}, r3.tmpl: {text: ok, tone: ok}}
  - caption: "With the drift task, the dry run on r2 runs frr-reload.py --test even in check mode. Its output is not empty, so the task says changed."
    run:
      cmd: ansible-playbook site.yml --check -l r2
      out: |
        TASK [Look for drift between running and the file] ****
        changed: [r2]
      hl: {"changed: [r2]": bad}
    pins: {now: drift}
    mark: {r2.drift: {text: changed, tone: bad}}
  - caption: "It is still a dry run, so the reload step (handler) is skipped: nothing is reloaded yet."
    run:
      out: |
        RUNNING HANDLER [reload frr] ****
        skipping: [r2]
      hl: {"skipping: [r2]": muted}
    pins: {now: reload}
    mark: {r2.reload: {text: skipping, tone: muted}}
  - caption: "The real run, on all three. r1 and r3 have no drift and skip Show the drift; r2 drifts, and the handler reloads r2 only."
    run:
      cmd: ansible-playbook site.yml
      out: |
        RUNNING HANDLER [reload frr] ****
        changed: [r2]
        PLAY RECAP ****
        r1   : ok=2    changed=0    unreachable=0    failed=0    skipped=1
        r2   : ok=4    changed=2    unreachable=0    failed=0    skipped=0
        r3   : ok=2    changed=0    unreachable=0    failed=0    skipped=1
      hl: {"changed: [r2]": warn, "changed=2": warn}
    mark: {r1.drift: {text: ok, tone: ok}, r3.drift: {text: ok, tone: ok}, r1.show: {text: skipping, tone: muted}, r2.show: {text: ok, tone: info}, r3.show: {text: skipping, tone: muted}, r2.reload: {text: changed, tone: warn}}
```

**Predict.** `frr-reload.py --test` will compare the file with `r2`'s running configuration and list the lines to delete and the lines to add. Which lines will they be, to undo the 3 a.m. change?

**Task 2.** Add a drift check after the template task. It runs `frr-reload.py --test` and counts as `changed` only when the output is not empty. It runs even in check mode, and it notifies the same handler. A `debug` task prints the difference when there is one. The tasks section of `site.yml` becomes:

```yaml
  tasks:
    - name: Put the rendered configuration on the router
      ansible.builtin.template:
        src: templates/frr.conf.j2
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

<details class="deeper"><summary>Going deeper: four ways to make a command honest</summary>

`changed_when` is one of several tools for a task Ansible can't inspect by itself:

| Tool | What it does | Use it when |
|---|---|---|
| `creates: /path` / `removes: /path` | skip the command if a file exists (or doesn't) | the command's effect is a file |
| `changed_when: <expression>` | decide `changed` from the result | the output says whether anything happened |
| `failed_when: <expression>` | decide `failed` from the result | a tool exits 0 on errors, or non-zero on success |
| `check_mode: false` | run even during `--check` | the command only reads |

The expression sees the registered result: `drift.rc`, `drift.stdout`, `drift.stderr` and
`drift.stdout_lines`. A sturdier version of Task 2's test would look for the heading itself,
`'Lines To' in drift.stdout`, so a future warning on standard output doesn't count as drift.

The cleaner answer, when one exists, is a real module: it reads the current state, compares, acts
only on a difference, and supports check mode and diff mode by itself. Vendor collections provide
these for most commercial routers (`junos_config`, `ios_config`, `eos_config`).

</details>

Look before you fix, then fix it:

```bash on:controller
ansible-playbook site.yml --check -l r2
ansible-playbook site.yml
```

```text
TASK [Look for drift between running and the file] *****************************
changed: [r2]

TASK [Show the drift] **********************************************************
ok: [r2] => {
    "drift.stdout_lines": [
        "",
        "Lines To Delete",
        "===============",
        "interface eth2",
        " no description",
        "exit",
        "interface lo",
        " no ip address 10.255.99.2/32",
        "exit",
        "",
        "Lines To Add",
        "============",
        "interface eth2",
        " description to-r1",
        "exit"
    ]
}

RUNNING HANDLER [reload frr] ***************************************************
skipping: [r2]
```

The real run shows the same drift for `r2` only, then:

```text
RUNNING HANDLER [reload frr] ***************************************************
changed: [r2]

PLAY RECAP *********************************************************************
r1                         : ok=2    changed=0    unreachable=0    failed=0    skipped=1    rescued=0    ignored=0
r2                         : ok=4    changed=2    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
r3                         : ok=2    changed=0    unreachable=0    failed=0    skipped=1    rescued=0    ignored=0
```

```on:r2
show running-config
```

```vendors
junos:
  cmd: |
    show configuration
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli/topics/topic-map/junos-configuartion-viewing.html
```

`interface eth2` says `description to-r1` again and `10.255.99.2/32` is gone. A third run reports `changed=0` everywhere.

### What happened

`frr-reload.py --test` compared the intended file with `r2`'s running configuration and printed the two lists. The `changed_when` turned "the list is not empty" into Ansible's `changed`, so drift now shows up in the recap like any other change. `check_mode: false` let this read-only command run during the dry run.

Notice that FRR changes a description by removing it and adding the new one; the reload sent exactly those lines and the address removal, nothing else. The drift task notified the same handler as the template task; on a run where both fire, the handler still runs once.

The playbook is now idempotent against the *device*, which is the only state that matters: run it nightly in `--check` mode and the recap is your drift report.

```quiz
question: "Someone edited r2 by hand at 3 a.m. Why didn't the template task alone notice?"
choices:
  - text: "It compares the rendered file with the file on r2, and the file wasn't touched; the edit was in FRR's running configuration"
    correct: true
    why: "Idempotent against the file is blind to the device; frr-reload.py --test compares with running configuration."
  - text: "Ansible skips routers changed in the last 24 hours"
    why: "There is no such rule; the template task simply looks at the wrong state."
  - text: "Check mode hides all changes"
    why: "Check mode reports predicted changes; the template task had none to report."
```

```quiz
question: "Why does the drift task need check_mode: false?"
choices:
  - text: "frr-reload.py --test only reads, so it must run even during a dry run to find drift"
    correct: true
    why: "In check mode Ansible would otherwise skip the command, and the dry run would see nothing."
  - text: "So it can apply the fix during --check"
    why: "It only reads; the handler would apply the fix on a real run."
  - text: "Because changed_when doesn't work in check mode"
    why: "changed_when works; the command simply wouldn't run without check_mode: false."
```

## Implementation notes

- **`frr-reload.py --test` exit code.** In FRR 10.4 it exits `0` whether or not it finds differences, so the drift check reads its output (`stdout`), not its return code. Its log lines (`INFO: …`) go to standard error and its file.
- **Comparison is semantic, not textual.** `frr-reload.py` parses both configurations into contexts (`interface eth2`, `router ospf`) before comparing. So line order and comments in the file don't count as drift, and `frr version`, which FRR adds itself, is ignored.
- Commercial routers solve the same problem in one of two ways. One is a candidate datastore and a compare command (`show | compare` on Junos). The other is a Network Configuration Protocol (NETCONF) `get-config` that the automation tool diffs. Ansible's network modules for them report drift the same way, through `changed` and `--diff`.

## Summary

- An operation is idempotent if doing it twice leaves things the same as doing it once. Setting a value is idempotent; appending to it is not.
- Ansible modules look at the current state first and report changed only when they changed something. A bare command always reports changed.
- You moved the reload into a handler, so it runs once, at the end of the play, and only when a task that notifies it reported a change.
- Check mode shows what a run would change without changing it, and diff mode shows the lines. Together they let a reviewer read a change before approving it.
- A hand edit on a router leaves the intended file untouched, so a task that compares only the file reports ok while the router runs something else.
- You added a drift check that compares the file with the running configuration, and it found and undid a hand edit on r2.
- A command that only reads can run in check mode too, and its output can decide whether it counts as a change.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Idempotent | doing it twice leaves things the same as doing it once | Idempotence |
| Changed | the report that a module found a difference and acted on it | Idempotence |
| Handler | a task that runs only when another task notifies it and reported a change | Handlers |
| Notify | what a task does to ask for a handler | Handlers |
| Check mode | a dry run: each module reports what it would change and changes nothing | Check mode and diff mode |
| Diff mode | a print of the before-and-after of each file | Check mode and diff mode |
| Drift | the difference between what the code says and what the device runs | Drift: the file is not the router |
| Drift check | the task that compares the intended file with the running configuration | Part 2 — Seeing a router someone changed by hand |
| Lines To Delete, Lines To Add | the two lists of what a reload would send to the router | Drift: the file is not the router |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check auto-iac-idempotence
```

## Security lens

- Drift is not always an honest 3 a.m. fix: an attacker with router access makes changes too. A scheduled `--check` run is a cheap tripwire, because it reports any running configuration the code didn't produce.
- Notice it: run `ansible-playbook site.yml --check` on a schedule and alert on any `changed` (here, a non-empty `Show the drift`).
- Stop it: reconcile automatically (the real run), keep `vtysh` access for emergency use only, and log every `vtysh` session on the routers.

## Further consideration

1. Reconciling drift automatically can undo an emergency fix that is keeping the network up. When should a pipeline report drift and wait for a human, and when should it fix it?
2. The handler reloads the whole configuration. On a router with thousands of lines, what does `frr-reload.py` still save you compared with a restart, and what might it still disturb?
3. `changed_when` turns any output into a change. What could go wrong if a future FRR version prints a warning on every `--test`?
4. Idempotence is easy for "set X to Y". How would you make "rotate this password every 90 days" idempotent?

## Reference

- [Ansible: Handlers, running operations on change](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_handlers.html): notify, run once, end of play (Concepts, Task 1).
- [Ansible: Validating tasks, check mode and diff mode](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_checkmode.html): `--check`, `--diff`, `check_mode: false` (Part 1, Task 2).
- [Ansible: Defining failure and changed (`changed_when`)](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_error_handling.html#defining-changed): turning output into `changed` (Task 2).
- [Ansible glossary: idempotency](https://docs.ansible.com/ansible/latest/reference_appendices/glossary.html): definition (Concepts).
- [FRR: Basic setup, frr-reload](https://docs.frrouting.org/en/latest/setup.html): `--reload` and `--test` (Concepts, Task 2).
- [FRR `tools/frr-reload.py.in`](https://github.com/FRRouting/frr/blob/master/tools/frr-reload.py.in): the "Lines To Delete" / "Lines To Add" headings of `--test` (Going deeper).
- [Stanford Encyclopedia of Philosophy, "Benjamin Peirce"](https://plato.stanford.edu/archives/sum2013/entries/peirce-benjamin/): Peirce named the idempotent (x^m = x) and the nilpotent in his 1870 Linear Associative Algebra (Introduction).
- [MacTutor, "Earliest Known Uses of Some of the Words of Mathematics (I)"](https://mathshistory.st-andrews.ac.uk/Miller/mathword/i/): Peirce's 1870 definition of idempotent, quoted; the memoir was reprinted in 1881 (Introduction).
- [Introduction to Ansible](https://docs.ansible.com/ansible/latest/getting_started/introduction.html): "Ansible does not change anything, even if the playbook runs multiple times" (Concepts, idempotence).
