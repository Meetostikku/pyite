# Testing a playbook: lint, check mode with diff, and assert

## Introduction

**Where we are.** `ans-primer` tells Ansible's story and outlines the layers of testing a playbook;
`ans-play-linux-hosts`, `ans-play-collections` and `ans-play-vault` built the project this lab tests: two web
servers set up by `site.yml`, with pinned collections and encrypted secrets.

**The problem: a playbook is code that changes real machines.** A mistake in it is found either before the
run, cheaply, or afterwards, on the servers. Three kinds of test answer three different questions: is the code
written the way the team agreed, what would this run change, and does each server now do what the data says.
This lab uses one tool for each: ansible-lint, check mode with diff, and `assert` tasks.

**Where lint came from.** The word *lint* is older than Ansible by decades. Stephen C. Johnson of Bell Labs wrote the original lint, a checker for C programs, and described it in a 1978 Bell Labs report, "Lint, a C Program Checker" (cited by Wikipedia, ["Lint (software)"](https://en.wikipedia.org/wiki/Lint_(software))).

In a 2017 post to the Unix Heritage Society mailing list, Johnson recalled that portability made such a checker much more important once Bell Labs bought an Interdata 8/32 computer, and that the name came from cleaning the lint trap of his clothes dryer while writing it, a job his program resembled: "the name was born" ([Johnson, Unix Heritage Society mailing list, 5 January 2017](https://www.tuhs.org/pipermail/tuhs/2017-January/009413.html)).

**Where ansible-lint and check mode came from.** `ans-primer` tells when each joined Ansible, in Going deeper: making command tasks honest.

**Where this lab fits.** This is the fourth lab of the series `ans-play` in the module `auto-ansible`, after
`ans-play-vault` and before `ans-play-network`, which uses the same kind of post-check on two routers.

## Before you start

- `ans-play-vault`: the project as it now stands, with its secrets encrypted.
- `auto-iac-idempotence`: check mode and diff mode on FRR, and why a playbook should report `changed` only for real changes.
- `ans-primer`: the outline of testing a playbook before it touches production.

The lab also assumes the web play from the first lab of the series: a templated home page, an nginx configuration with a handler, and the play recap's counts.

## Scenario

Before the team lets `site.yml` run on a schedule, it wants three things done the same way for every change:

1. **Before review:** the code follows the team's rules, checked by a program, not by whoever reviews it.
2. **Before the change:** a preview of exactly what would change on each server, kept with the change request.
3. **After the change:** proof that each server now serves what the data says, from a user's point of view.

The tools are ansible-lint, `--check --diff`, and a playbook of `assert` tasks. And a colleague's `maintenance.yml`, written in a hurry, is the first thing the linter will look at.

| Node | Platform | Role | Management address |
|---|---|---|---|
| `ctl` | Debian 13, ansible-core 2.19, ansible-lint 25 | the Ansible control node | `eth1` `192.168.0.10/24` |
| `srv1` | Debian 13, nginx | web server, managed by Ansible | `eth1` `192.168.0.21/24` |
| `srv2` | Debian 13, nginx | web server, managed by Ansible | `eth1` `192.168.0.22/24` |
| `r1` | FRR 10.4, AS65001 | router (`ans-play-network`) | `eth1` `192.168.0.1/24` |
| `srl1` | Nokia SR Linux 25.10, AS65002 | router (`ans-play-network`) | `e1-1` `192.168.0.2/24` |

## Concepts for this lab

### Three tests, three questions

| Test | When | Question it answers | Touches the servers? |
|---|---|---|---|
| ansible-lint | before review | is the code written the way the team agreed? | no: it only reads files on `ctl` |
| `--check --diff` | before the change | what would this run change, line by line? | it logs in and compares, but changes nothing |
| `assert` post-checks | after the change | does each server now do what the data says? | it reads, as a user would |

None of them replaces the others. Lint can't know what is on a server; check mode can't know whether the site works; a post-check can't stop a bad change before it happens.

### ansible-lint and its profiles

ansible-lint reads playbooks, roles and variable files and reports code that breaks one of its **rules**: a missing task name, a short module name, a command that always reports `changed`. Each rule has an id, such as `fqcn` (for fully qualified collection name, a module's full name) or `name[casing]`, and documentation of why it exists.

Rules are grouped into **profiles**, from lenient to strict: `min`, `basic`, `moderate`, `safety`, `shared`, `production`; each includes the ones before it (ansible-lint docs, "Profiles"). `production` is the strictest.

Its settings live in `.ansible-lint` in the project (ansible-lint docs, "Configuration"). Three matter here:

| Setting | Means |
|---|---|
| `profile: production` | the set of rules to apply |
| `offline: true` | don't install the project's collection requirements and don't refresh rule schemas from the Internet. This site has none, and ansible-lint would otherwise try |
| `exclude_paths: [collections/]` | don't lint the installed collections: they are someone else's code |

Why profiles rather than one fixed rule set? The profiles page gives the intent in one sentence: they "gradually increase the strictness of rules as your Ansible content lifecycle matures" (ansible-lint docs, "Profiles"). So a project can start at a lenient profile, fix what it reports, and move up a profile when it is ready, instead of facing every rule on the first day.

ansible-lint exits with status 0 when the profile passes and with a non-zero status when it doesn't, so a pipeline can stop on its result.

### Check mode, and what it can't see

`--check` runs every task in **check mode**: each module works out what it *would* do and reports `changed` or `ok`, without doing it. `--diff` adds the lines a file would gain or lose. A module that doesn't support check mode reports nothing and does nothing (Ansible docs, "Validating tasks: check mode and diff mode").

In the guide's words, "Ansible runs without making any changes on remote systems", and "modules that support check mode report the changes they would have made" (Ansible docs, "Validating tasks: check mode and diff mode").

A preview is only as good as what each task can know on its own. When one task's result depends on an earlier task really happening (a service started from a package that check mode didn't really install), the preview can be wrong. For this lab's change, a new title in a template, each task can know exactly, so the preview is exact.

### assert: tests written as tasks

`ansible.builtin.assert` evaluates a list of conditions, `that:`, and fails the host if any is false, with `fail_msg`; otherwise it passes, with `success_msg`. A post-check playbook fetches what a user would see and asserts on it. It must test the *result*, not what a task reported: a template task saying `changed` proves only that a file was written, not that nginx serves it.

## Part 1 — The rules, checked by a program

### The idea

The colleague's `maintenance.yml` works. It deletes old compressed nginx logs and keeps `hello` installed:

```text
# maintenance.yml: a colleague's weekly clean-up, written in a hurry (ans-play-testing lints it)
- hosts: servers
  become: yes
  tasks:
  - name: clean old logs
    shell: find /var/log/nginx -name '*.gz' -mtime +30 -delete
  - apt: name=hello state=latest
```

Working is not the bar. Every run of it reports `changed` for the `find`, whether it deleted anything or not, so its recap never says whether anything happened. `state=latest` upgrades `hello` whenever a newer one appears, untested. And nobody reading a run's output can tell what the second task was. The linter finds these, and a few smaller ones, by rule.

```show
title: "How ansible-lint judges a project"
text: "Step through one ansible-lint run with the production profile, then the run after the rewrite."
simplifies: "Two of the ten findings are shown in full; the summary lists all ten, and the result line is broken in two. The vault warnings above it are left out."
scene: {type: terminal, host: "root@ctl: /root/ans", prompt: "#", from: "ans-play-testing, ansible-lint 25.2.1 on ctl"}
simulate:
  - caption: "Each finding starts with its rule id and message, then the file and line. maintenance.yml line 6 uses the short name shell, not the full name (FQCN)."
    run:
      cmd: ansible-lint
      out: |
        fqcn[action-core]: Use FQCN for builtin module actions (shell).
        maintenance.yml:6:5 Use `ansible.builtin.shell` or `ansible.legacy.shell` instead.
      hl: {"fqcn[action-core]": bad, "maintenance.yml:6:5": info}
  - caption: "The find command on line 5 always reports changed, so the rule no-changed-when flags the task, by its name."
    run:
      out: |
        no-changed-when: Commands should not change things if nothing needs doing.
        maintenance.yml:5 Task/Handler: clean old logs
      hl: {"no-changed-when": bad, "maintenance.yml:5": info}
  - caption: "The summary lists each rule broken, with how often, and the rule set (profile) it belongs to."
    run:
      out: |
        # Rule Violation Summary

          1 no-free-form profile:basic tags:syntax,risk
          1 name profile:basic tags:idiom
          1 name profile:basic tags:idiom
          1 yaml profile:basic tags:formatting,yaml
          1 yaml profile:basic tags:formatting,yaml
          1 name profile:basic tags:idiom
          1 package-latest profile:basic tags:idempotency
          1 no-changed-when profile:basic tags:command-shell,idempotency
          2 fqcn profile:basic tags:formatting
      hl: {"2 fqcn": bad}
  - caption: "The last line says which rule set was required (production) and which one the project meets (min), and ansible-lint exits non-zero."
    run:
      out: |
        Failed: 10 failure(s), 0 warning(s) on 12 files.
        Profile 'production' was required, but 'min' profile passed.
      hl: {"Failed: 10 failure(s)": bad, "'min' profile passed": warn}
  - caption: "After the rewrite with find, file and apt by their FQCNs, the same command passes the production profile and exits 0."
    run:
      cmd: ansible-lint
      out: "Passed: 0 failure(s), 0 warning(s) on 12 files. Profile 'production' was required, and it passed."
      hl: {"Passed: 0 failure(s)": ok, "and it passed": ok}
```

**Predict.** `maintenance.yml` has seven lines of YAML (YAML Ain't Markup Language). How many findings do you expect, and which line has the most?

First, see the findings. Write the settings file and run the linter:

```bash on:ctl
cd /root/ans
cat > .ansible-lint <<'YAML'
---
# ansible-lint's settings for this project
profile: production     # the strictest of the built-in rule sets
offline: true           # never try to download collections or check for updates
exclude_paths:
  - collections/        # installed collections are other people's code
YAML
ansible-lint
```

```text
# Rule Violation Summary

  1 no-free-form profile:basic tags:syntax,risk
  1 name profile:basic tags:idiom
  1 name profile:basic tags:idiom
  1 yaml profile:basic tags:formatting,yaml
  1 yaml profile:basic tags:formatting,yaml
  1 name profile:basic tags:idiom
  1 package-latest profile:basic tags:idempotency
  1 no-changed-when profile:basic tags:command-shell,idempotency
  2 fqcn profile:basic tags:formatting

Failed: 10 failure(s), 0 warning(s) on 12 files. Profile 'production' was required, but 'min' profile passed.
```

Above the summary each finding has its rule, file and line, for example:

```text
fqcn[action-core]: Use FQCN for builtin module actions (shell).
maintenance.yml:6:5 Use `ansible.builtin.shell` or `ansible.legacy.shell` instead.
no-changed-when: Commands should not change things if nothing needs doing.
maintenance.yml:5 Task/Handler: clean old logs
```

| Finding | What it asks for |
|---|---|
| `name[play]`, `name[missing]` | every play and task has a name, so a run's output says what each step is |
| `name[casing]` | names start with a capital letter |
| `yaml[truthy]` | `true`/`false`, not `yes`/`no`, which YAML 1.2 doesn't read as booleans |
| `yaml[indentation]` | list items indented under their key |
| `fqcn[action-core]` | `ansible.builtin.shell`, not `shell` |
| `no-free-form` | module arguments as YAML keys, not as one `name=hello state=latest` string |
| `no-changed-when` | a command must say when it changed something, or not be a command |
| `package-latest` | install a package, don't upgrade it on every run |

`site.yml` and the rest of the project have no findings: they were written with fully qualified collection names (FQCNs) and task names from the start.

**Task 1.** Rewrite `maintenance.yml` so the project passes the production profile. Replace the `find` command with modules that report `changed` only when they delete something:

```bash on:ctl
cd /root/ans
cat > maintenance.yml <<'YAML'
---
# maintenance.yml: the weekly clean-up on the web servers
- name: Weekly maintenance on the web servers
  hosts: servers
  become: true
  tasks:
    - name: Find nginx logs older than 30 days
      ansible.builtin.find:
        paths: /var/log/nginx
        patterns: "*.gz"
        age: 30d
      register: old_logs

    - name: Delete them
      ansible.builtin.file:
        path: "{{ item.path }}"
        state: absent
      loop: "{{ old_logs.files }}"

    - name: Keep hello installed
      ansible.builtin.apt:
        name: hello
        state: present
YAML
ansible-lint
```

| Line | What it does |
|---|---|
| `ansible.builtin.find` with `age: 30d` | lists files matching `*.gz` that are older than 30 days; it only reads, so it reports `ok` |
| `register: old_logs` | keeps the module's result, whose `files` list holds each match |
| `loop: "{{ old_logs.files }}"` | runs the next task once per file found; `item` is the current one |
| `state: absent` | the file must not exist: `changed` when it deletes one, `ok` when it is already gone |

### What happened

```text
Passed: 0 failure(s), 0 warning(s) on 12 files. Profile 'production' was required, and it passed.
```

The new version does the same job, and its recap now means something: the delete task reports `changed` once per log it removed, and nothing when there were none. The Predict: ten findings, and the `apt` line had four of them.

Above the result, ansible-lint also warns that it couldn't decrypt the two `vault.yml` files: it doesn't read the vault passwords, and it skips those files' variable checks. That is expected; the Implementation notes say more.

```quiz
question: "Why does no-changed-when flag the original find command, even though the command works?"
choices:
  - text: "A command always reports changed, so the recap can't tell a run that deleted logs from one that didn't"
    correct: true
    why: "Ansible can't know what a command did. Either tell it with changed_when, or use modules that know, as the rewrite does."
  - text: "shell is forbidden in the production profile"
    why: "shell is allowed; the rules ask for its FQCN and for a way to report changes truthfully."
  - text: "find can't run with become"
    why: "It can; the finding is about what the task reports, not about whether it runs."
```

## Part 2 — A preview before the change

### The idea

The team wants a new title on the site: *Lab web, managed by Ansible*. That is one variable in `group_vars/servers/web.yml`. Before it reaches the servers, the change request should carry the exact preview: which servers, which files, which lines.

```show
title: "A check-mode run with diff"
text: "Step through the preview of the new title, as preview.txt holds it."
simplifies: "Only the home page's task and the recap are shown, with the recap's column padding removed; every other task compares the same way and reports ok."
scene: {type: terminal, host: "root@ctl: /root/ans", prompt: "#", from: "ans-play-testing, ansible-core 2.19.11 on ctl"}
simulate:
  - caption: "The title changes in the servers' variables, and the check-mode run saves its output, errors included, in preview.txt."
    run:
      cmd: "sed -i 's/^site_title: .*/site_title: Lab web, managed by Ansible/' group_vars/servers/web.yml"
      out: ""
  - caption: "For the home page, the module compared the rendered page with the server's copy. --diff prints the difference: one line out, one line in, with the unchanged line after it."
    run:
      cmd: "ansible-playbook site.yml --check --diff > preview.txt 2>&1; cat preview.txt"
      out: |
        TASK [The home page] ***********************************************************
        --- before: /var/www/site/index.html
        +++ after: /root/.ansible/tmp/ansible-local-3275abgdb3nw/tmpgmlab2na/index.html.j2
        @@ -1,2 +1,2 @@
        -<h1>Lab web</h1>
        +<h1>Lab web, managed by Ansible</h1>
         <p>Served by srv2</p>
        changed: [srv2]
      hl: {"-<h1>Lab web</h1>": bad, "+<h1>Lab web, managed by Ansible</h1>": ok}
  - caption: "One task would change per server, and no handler is in the run: nginx's configuration stays the same. Check mode wrote nothing; the servers still serve the old title."
    run:
      out: |
        PLAY RECAP *********************************************************************
        srv1 : ok=17 changed=1 unreachable=0 failed=0 skipped=0 rescued=0 ignored=0
        srv2 : ok=17 changed=1 unreachable=0 failed=0 skipped=0 rescued=0 ignored=0
      hl: {"changed=1": warn}
```

**Predict.** Which tasks will the preview say would change, and will the handler appear in it?

**Task 2.** Change the title and save the check-mode preview to `preview.txt`:

```bash on:ctl
cd /root/ans
sed -i 's/^site_title: .*/site_title: Lab web, managed by Ansible/' group_vars/servers/web.yml
ansible-playbook site.yml --check --diff > preview.txt 2>&1
cat preview.txt
```

| Line | What it does |
|---|---|
| `sed -i 's/^site_title: .*/…/'` | replaces the whole `site_title:` line in the servers' variables |
| `--check --diff` | check mode, with the lines each file would change |
| `> preview.txt 2>&1` | saves both the output and any errors in one file |

### What happened

```text
TASK [The home page] ***********************************************************
--- before: /var/www/site/index.html
+++ after: /root/.ansible/tmp/ansible-local-3275abgdb3nw/tmpgmlab2na/index.html.j2
@@ -1,2 +1,2 @@
-<h1>Lab web</h1>
+<h1>Lab web, managed by Ansible</h1>
 <p>Served by srv2</p>
changed: [srv2]

PLAY RECAP *********************************************************************
srv1                       : ok=17   changed=1    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
srv2                       : ok=17   changed=1    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

One task per server, one line each, and no handler: the page changes, nginx's configuration doesn't, so nginx needn't reload. That's the Predict, and exactly the scope of the change. `curl -s http://srv1:8080/` still shows the old title: check mode changed nothing.

Anyone reviewing the change can now read what it will do. If the preview had shown the nginx configuration changing too, that would be a reason to ask why before approving.

```quiz
question: "A playbook installs a package and then starts its service. What can a --check run on a fresh server report for the service task?"
choices:
  - text: "Possibly a failure or a wrong answer: check mode didn't really install the package, so the service doesn't exist yet"
    correct: true
    why: "Each task in check mode works out its own result; it can't see changes an earlier task only pretended to make."
  - text: "changed, exactly as a real run would"
    why: "Only if the service task can know that without the package; usually it can't."
  - text: "Nothing: check mode skips service tasks"
    why: "Check mode runs every task that supports it; modules that don't support it report nothing and do nothing."
```

## Part 3 — Proof after the change

### The idea

Apply the change, then prove it worked the way a user would see it: fetch each server's home page over the Hypertext Transfer Protocol (HTTP) and assert that it says what the data says. The fetch runs on `ctl` (`delegate_to: localhost`), so it goes over the network like a real visitor's request, through nginx, not by reading a file on the server.

A post-check must be able to fail. If it can't, it tests nothing. So test it the other way too: give it a title the servers don't serve, and it must fail.

```show
title: "verify.yml's requests, live"
text: "Run ansible-playbook verify.yml while this card is live: each request is ctl asking a server for its home page over HTTP."
live:
  link: ctl:eth1
  filter: HTTP
```

```show
title: "verify.yml, step by step"
text: "Step through the post-check for srv1, once with the real title and once with a wrong one."
simplifies: "The HTTP request and answer are drawn as one frame each; srv2 is checked the same way at the same time."
tables:
  "verify.yml on srv1":
    columns: [site_title, "status 200", "title in page", result]
    rows: []
simulate:
  - caption: "The uri task runs on ctl and requests http://192.168.0.21:8080/, as a browser would."
    send: [{path: [ctl, sw1, srv1], label: "GET / :8080", color: "#1c7ed6"}, {path: [srv1, sw1, ctl], label: "200 <h1>Lab web, managed…", color: "#2b8a3e", at: 0.9}]
  - caption: "assert checks the status, the h1 built from site_title, and the Served by line. All three hold."
    tables: {"verify.yml on srv1": {set: [["Lab web, managed by Ansible", "yes", "yes", "ok"]]}}
  - caption: "Run again with -e site_title=Wrong. The page is the same, but the assert now looks for <h1>Wrong</h1>, which isn't there: the host fails with fail_msg."
    send: [{path: [ctl, sw1, srv1], label: "GET / :8080", color: "#1c7ed6"}, {path: [srv1, sw1, ctl], label: "200 <h1>Lab web, managed…", color: "#2b8a3e", at: 0.9}]
    tables: {"verify.yml on srv1": {set: [["Lab web, managed by Ansible", "yes", "yes", "ok"], ["Wrong", "yes", "no", "failed"]]}}
```

```show
title: "verify.yml's output, pass and fail"
text: "Step through the post-check's two runs, with the real title and with -e site_title=Wrong."
simplifies: "Output trimmed to the assert task, the error and srv1's recap line, with its column padding removed; the fatal line is broken in two. srv2 prints the same."
scene: {type: terminal, host: "root@ctl: /root/ans", prompt: "#", from: "ans-play-testing, ansible-core 2.19.11 on ctl"}
simulate:
  - caption: "The page each server serves holds the title the data gives. The assert's quiet: true keeps each pass to one line."
    run:
      cmd: ansible-playbook verify.yml
      out: |
        TASK [The page is the one the data describes] **********************************
        ok: [srv1]
        ok: [srv2]
      hl: {"ok: [srv1]": ok, "ok: [srv2]": ok}
  - caption: "With a title the servers don't serve, the assert fails with its own message (fail_msg), and the error says where the task is in verify.yml."
    run:
      cmd: ansible-playbook verify.yml -e site_title=Wrong
      out: |
        [ERROR]: Task failed: Action failed: srv1 doesn't serve 'Wrong' on port 8080
        Origin: /root/ans/verify.yml:14:7
      hl: {"srv1 doesn't serve 'Wrong' on port 8080": bad}
  - caption: "The assertion field names the one condition that was false: the heading. The status was still 200, and Served by srv1 was still there."
    run:
      out: |
        fatal: [srv1]: FAILED! => {"assertion": "(\"<h1>\" ~ site_title ~ \"</h1>\") in page.content",
         "changed": false, "evaluated_to": false, "msg": "srv1 doesn't serve 'Wrong' on port 8080"}
      hl: {"\"evaluated_to\": false": bad}
  - caption: "The recap counts the failure, failed=1, and the run exits non-zero, so a pipeline stops here."
    run:
      out: "srv1 : ok=1 changed=0 unreachable=0 failed=1 skipped=0 rescued=0 ignored=0"
      hl: {"failed=1": bad}
```

**Predict.** With `-e site_title=Wrong`, which of the three conditions fails, and what does the recap say?

**Task 3.** Write `verify.yml`, apply the change with `site.yml`, then verify:

```bash on:ctl
cd /root/ans
cat > verify.yml <<'YAML'
---
# verify.yml: after a change, prove that every server serves what the variables say
- name: Verify the web servers
  hosts: servers
  gather_facts: false
  tasks:
    - name: Fetch the home page from ctl, as a user would
      ansible.builtin.uri:
        url: "http://{{ ansible_host }}:{{ web_port }}/"
        return_content: true
      register: page
      delegate_to: localhost

    - name: The page is the one the data describes
      ansible.builtin.assert:
        that:
          - page.status == 200
          - ("<h1>" ~ site_title ~ "</h1>") in page.content
          - ("Served by " ~ inventory_hostname) in page.content
        fail_msg: "{{ inventory_hostname }} doesn't serve '{{ site_title }}' on port {{ web_port }}"
        success_msg: "{{ inventory_hostname }} serves '{{ site_title }}'"
        quiet: true
YAML
ansible-playbook site.yml && ansible-playbook verify.yml
ansible-playbook verify.yml -e site_title=Wrong
```

| Line | What it does |
|---|---|
| `gather_facts: false` | the checks need no facts, so the play skips collecting them |
| `ansible.builtin.uri` with `return_content: true` | makes an HTTP request and keeps the page's text in the result |
| `delegate_to: localhost` | runs this task on `ctl` instead of on the server, while the host's variables stay the server's |
| `"<h1>" ~ site_title ~ "</h1>"` | `~` joins strings in Jinja2: the heading the page should contain |
| `quiet: true` | a passing assert prints just `ok: [srv1]`; add `-v` to see its `success_msg`. Without `quiet`, every pass prints its message |
| `&&` | runs `verify.yml` only if `site.yml` succeeded |

### What happened

The apply reports `changed=1` per server, the home page, as the preview said. Then the post-check:

```text
TASK [The page is the one the data describes] **********************************
ok: [srv1]
ok: [srv2]
```

`quiet: true` keeps a pass to one line per host. `ansible-playbook verify.yml -v` adds the `success_msg`:
`ok: [srv1] => {"changed": false, "msg": "srv1 serves 'Lab web, managed by Ansible'"}`. With the wrong title:

```text
[ERROR]: Task failed: Action failed: srv1 doesn't serve 'Wrong' on port 8080
Origin: /root/ans/verify.yml:14:7
...
fatal: [srv1]: FAILED! => {"assertion": "(\"<h1>\" ~ site_title ~ \"</h1>\") in page.content", "changed": false, "evaluated_to": false, "msg": "srv1 doesn't serve 'Wrong' on port 8080"}
...
srv1                       : ok=1    changed=0    unreachable=0    failed=1    skipped=0    rescued=0    ignored=0
```

The Predict: the second condition fails, and `assertion` names it. The status was still 200 and the page still said *Served by srv1*. `failed=1` per host and a non-zero exit status mean a pipeline would stop here. The three tests together are the pipeline the team asked for: lint, preview, apply, verify.

```quiz
question: "Why does verify.yml fetch the page from ctl instead of reading index.html on the server?"
choices:
  - text: "Reading the file only proves the file is there; fetching it proves nginx serves it on the right port, as a user sees it"
    correct: true
    why: "A wrong port, a stopped nginx or a missing reload would all leave the file correct and the site broken."
  - text: "Reading files on the server needs become"
    why: "index.html is world-readable; the reason is what the test proves, not permissions."
  - text: "uri can't run on the servers"
    why: "It can, but then the request would come from the server itself, not over the network like a visitor's."
```

## Implementation notes

- **ansible-lint and Vault.** ansible-lint loads variable files to check them, and warns `Decryption failed (no vault secrets were found that could decrypt)` for the vaulted ones; it then skips their variable checks. The project still passes. Running it with the vault passwords available is possible but unnecessary for linting.
- **Lint and `offline`.** Without `offline: true`, ansible-lint tries to install the project's `collections/requirements.yml` before linting. Here that would only fail; with `offline` it says so in one warning (`Skipped installing collection dependencies due to running in offline mode`).
- **The linter's version.** Debian 13's ansible-lint package is 25.2.1, packaged as `25.6.1+really25.2.1`. Rules change between releases, so pin the linter's version with the collections when a pipeline depends on its verdict.

## Summary

- Three tests answer three questions: lint asks whether the code follows the team's rules, check mode with diff asks what a run would change, and a post-check asks whether each server now does what the data says. None replaces the others.
- ansible-lint groups its rules into profiles from lenient to strict, so a project can start at an easy one and move up. Its exit status lets a pipeline stop on the result.
- You rewrote a colleague's playbook until the project passed the production profile. The new version reports a change only when it really deletes a log, so its recap means something again.
- A preview is only as good as what each task can know on its own. When a task depends on an earlier one really happening, check mode can be wrong; for a new title in a template it is exact.
- You saved a preview showing one changed line on each server, and no handler, before anything was changed.
- A post-check tests the result a user sees, not what a task reported. Yours fetched each home page from the control node, over the network and through nginx.
- A post-check must be able to fail. Given a title the servers don't serve, yours failed on the condition about the title and ended the run with a non-zero exit status.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| ansible-lint | a program that reads playbooks, roles and variable files and reports code that breaks its rules | ansible-lint and its profiles |
| Rule | one thing the linter checks, with an id and documentation of why it exists | ansible-lint and its profiles |
| Profile | a set of rules; the profiles run from lenient to strict and each includes the ones before it | ansible-lint and its profiles |
| Finding | one report from the linter, with its rule, file and line | Part 1 — The rules, checked by a program |
| Check mode | a run in which each module reports what it would do without doing it | Check mode, and what it can't see |
| Diff | the lines a file would gain or lose, added to the output | Check mode, and what it can't see |
| Assert | a task that evaluates a list of conditions and fails the host if any is false | assert: tests written as tasks |
| Post-check | a playbook that fetches what a user would see after a change and asserts on it | assert: tests written as tasks |
| Delegation | running a task on another machine, here the control node, with the host's own variables | Part 3 — Proof after the change |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ans-play-testing
```

## Security lens

- **Lint for risk, too.** Several rules exist for safety, not style: `package-latest` stops untested upgrades, and `risky-file-permissions` asks for an explicit `mode` on files that could otherwise be created readable by everyone. They belong to the `safety` profile, which `production` includes.
- **A preview may hold secrets.** `preview.txt` is the full diff of a run. Tasks with `no_log` stay hidden in it, but any secret in a task without `no_log` would be written there and into the change request.
- **Post-checks are monitoring's first draft.** `verify.yml` tests the site once, right after a change. The same assertions, run on a schedule, notice a server that a person broke by hand.

## Further consideration

1. ansible-lint passed, check mode showed one line, verify passed. What kind of mistake could still get through all three?
2. `verify.yml` tests the home page. What else should it assert about these servers, from what you built in the earlier labs?
3. Who should be allowed to merge a change whose preview shows a different scope from what the change request describes?

## Reference

- [ansible-lint, Profiles](https://docs.ansible.com/projects/lint/profiles/): `min` to `production`, and which rules each adds, profiles "gradually increase the strictness of rules" (Concepts, Part 1)
- [ansible-lint, Configuration](https://docs.ansible.com/projects/lint/configuring/#ansible-lint-configuration): `.ansible-lint`, `profile`, `offline`, `exclude_paths` (Part 1)
- [ansible-lint rule `fqcn`](https://docs.ansible.com/projects/lint/rules/fqcn/): full module names (Part 1)
- [ansible-lint rule `name`](https://docs.ansible.com/projects/lint/rules/name/): `name[play]`, `name[missing]`, `name[casing]` (Part 1)
- [Ansible docs, Check mode and diff mode](https://docs.ansible.com/projects/ansible/latest/playbook_guide/playbooks_checkmode.html#check-mode-dry): what check mode runs, and modules that don't support it (Concepts, Part 2)
- [`ansible.builtin.find`](https://docs.ansible.com/projects/ansible/latest/collections/ansible/builtin/find_module.html): `paths`, `patterns`, `age` (Part 1)
- [`ansible.builtin.uri`](https://docs.ansible.com/projects/ansible/latest/collections/ansible/builtin/uri_module.html): `return_content`, `status` (Part 3)
- [`ansible.builtin.assert`](https://docs.ansible.com/projects/ansible/latest/collections/ansible/builtin/assert_module.html): `that`, `fail_msg`, `success_msg`, `quiet` (Part 3)
- Stephen C. Johnson, [post to the Unix Heritage Society mailing list, "What sparked lint?"](https://www.tuhs.org/pipermail/tuhs/2017-January/009413.html), 5 January 2017: portability and the Interdata 8/32, the name from the dryer's lint trap (Introduction)
- Wikipedia, ["Lint (software)"](https://en.wikipedia.org/wiki/Lint_(software)): Johnson's report "Lint, a C Program Checker", Bell Labs, 1978 (Introduction)
