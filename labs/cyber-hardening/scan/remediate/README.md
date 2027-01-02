# Remediation the scanner writes: Ansible, bash and --remediate

## Introduction

**What this lab is about.** Lesson `baseline-primer` tells how the Security Content Automation Protocol (SCAP) came about, and shows that most rules in the content carry ready-made fixes. In lab `baseline-scan-fix-by-hand` you fixed seven findings yourself, one at a time. That doesn't scale to hundreds of findings on many servers, so this lab lets the scanner write the fix: an Ansible playbook, a bash script, or a fix applied during the scan. The real work moves from typing the fix to reviewing it before it runs as root.

**Where Ansible came from.** The playbook is the form this lab reads most closely. Michael DeHaan made the first commit of Ansible, titled "Genesis.", on 23 February 2012 ([ansible/ansible, first commit](https://github.com/ansible/ansible/commit/f31421576b00f0b167cdbe61217c31c21a41ac02)). Red Hat announced on 16 October 2015 that it had agreed to acquire Ansible, Inc., and described Ansible's approach as simple and agentless ([Red Hat press release](https://www.redhat.com/en/about/press-releases/red-hat-acquire-it-automation-and-devops-leader-ansible)).

**Where this lab fits.** This is the fourth lab of the scan series in the module "Hardening to a baseline in practice", after `baseline-scan-fix-by-hand`. The next lab, `baseline-scan-deviations`, deals with the findings no fix can close on this server. Lesson `auto-iac-idempotence` teaches Ansible itself in depth.

## Before you start

- `baseline-scan-fix-by-hand`: the full rescan `stig-2.xml`, the `rule-result` helper, and how `sshd` drop-in files override each other.
- `baseline-primer`, the "Fixes come with the rules" part: where the generated fixes come from.
- Ansible helps but isn't required: `auto-iac-idempotence` teaches playbooks, tasks and idempotence in depth.

## Scenario

In the last lab you fixed seven rules by hand, and it took a whole lab. `srv1` still fails 143 rules of the Security Technical Implementation Guide (STIG) profile, and next quarter there will be fifty servers like it. Fixing by hand doesn't scale.

The good news: the rules you scan with also carry a ready-made fix for most rules. OpenSCAP can collect those fixes into an Ansible playbook or a bash script. A change ticket has approved the account and password rules only: 22 rules, listed in `/root/accounts.rules`. In this lab you scan just those 22, let OpenSCAP write the fix, read what it will do before you run it, apply it, and prove it with a rescan.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (AlmaLinux 10, systemd) | the server to harden; the scanner runs here | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (AlmaLinux 10, systemd) | the administrators' workstation | `eth1` `192.168.1.20/24` |

> **What's real here, and what is staged.** The scanner, the content, the generated playbook and script, and every change they make to `srv1` are real; nothing in this lab is animated instead of run. Two things are set up for the exercise.
>
> The change ticket is a file the lab wrote into `/root/accounts.rules` when `srv1` started. And `srv1` is a container, not a whole server: it shares the lab virtual machine's (VM's) kernel (lesson `baseline-reading-what-a-container-cant-show`). That doesn't touch the 22 account rules, which only change files `srv1` owns. It does explain one oddity you'll meet in Part 2: the playbook checks for a `kernel-core` package, and the lab image installs one so the content treats `srv1` as a full system, although that kernel never boots (lesson `baseline-primer`).
>
> On a real estate, the playbook would run from one control machine over Secure Shell (SSH) to all fifty servers; here it runs on `srv1` against itself.

## Concepts for this lab

### Fixes live in the content

The SCAP Security Guide (SSG) is the set of rules `oscap` scans with. Each rule in it can carry `fix` elements: ready-to-run code that makes the rule pass. In this content most rules have two, a shell script fix and an Ansible fix; some have more (lesson `baseline-primer`, the Fixes part).

`oscap` can use those fixes in three ways:

| Way | Command | What you get |
|---|---|---|
| playbook | `oscap xccdf generate fix --fix-type ansible` | an Ansible playbook you can read, review, commit and run on many hosts |
| script | `oscap xccdf generate fix --fix-type bash` | one bash script with a block per rule |
| in place | `oscap xccdf eval --remediate` | the scanner scans, runs each failed rule's fix, then checks again |

The first two only write a file; nothing changes until you run it. The third changes the system during the scan.

Ansible is an automation tool with lessons of its own. For this lab you need three ideas. A **playbook** is a list of **tasks**. Each task calls a **module** with arguments, such as `lineinfile`, which means "make sure this line is in this file". And a good playbook is **idempotent**: running it again changes nothing that is already right.

Ansible's own glossary defines the word: an operation is idempotent if doing it once gives exactly the same result as doing it repeatedly without anything else happening in between ([Ansible glossary, Idempotency](https://docs.ansible.com/ansible/latest/reference_appendices/glossary.html)).

A module like lineinfile is described in those terms: it ensures a particular line is in a file, a state to reach rather than a step to repeat. That is what lets one playbook both reach a baseline and keep it.

Ansible is also agentless: it reaches each host over a temporary SSH connection, with nothing to install on the server first. For hardening, that is a real advantage. The same tool that changes a setting can reach a freshly built server before anything else is on it.

### Fixes from results, not from the profile

`generate fix` can start from two places. From the **profile**, it writes fixes for every rule the profile selects, whether or not your server fails them. From a **results file** (a scan you already ran), it writes fixes only for the rules that **failed** in that scan.

Start from results almost always. The file is smaller, it fixes only what's actually wrong, and it stays inside the change ticket if the scan did.

How do you keep the scan inside the ticket? Measured on the lab, the `--rule` option of `generate fix` is ignored, so you can't narrow the fix itself. Instead you narrow the scan: `oscap xccdf eval` with one `--rule` per rule in the ticket.

The fixes use the profile's **values**: the numbers a profile picks for a rule, such as a minimum password length. The generated playbook gathers them in a `vars:` block at the top. A reviewer sees "minimum password length 15" in one place instead of hunting through 4000 lines.

### Generated is not reviewed

Generated fixes are written to be correct in general, not for your system. A password rule can lock out a service account. A lockout rule with no automatic unlock can lock out root. So before you run one: read the `vars`, read the tasks for anything that restarts a service or changes how people log in, and run it on a test system first. That review is what change tickets are for.

The guide to configuration checklists from the National Institute of Standards and Technology (NIST), Special Publication (SP) 800-70, gives the same order of work for any checklist that changes settings: back up the product's configuration first, validate the checklist's impact on a test system where possible, and roll it out to pilot groups with a cooling-off period before deploying it everywhere ([NIST SP 800-70 Rev. 5 §4.4](https://csrc.nist.gov/pubs/sp/800/70/r5/final)).

Ansible offers a dry run, its check mode, which reports what would change without changing it. Its glossary warns that check mode doesn't account for unexpected command failures or cascade effects, and is no substitute for a good staging environment.

## Part 1 — Scan just the change's scope

### Why

A change ticket names what may change. If you generate fixes from the full scan, the playbook would touch SSH, the boot loader and the audit system too, none of which the ticket approved. Scoping the scan is the simplest way to keep the fix inside the ticket.

### How

`/root/accounts.rules` lists the 22 rules by their short names, such as `accounts_password_pam_minlen`. `oscap` wants each rule's full id, which is the short name with `xccdf_org.ssgproject.content_rule_` in front. `sed` adds that prefix to each line and turns it into a `--rule` option:

```bash on:srv1
cat /root/accounts.rules
ds=/usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml
cd /srv/scans
oscap xccdf eval --profile xccdf_org.ssgproject.content_profile_stig \
  $(sed 's/^/--rule xccdf_org.ssgproject.content_rule_/' /root/accounts.rules) \
  --results accounts-1.xml $ds > /dev/null
grep -o '<result>[a-z]*</result>' accounts-1.xml | sort | uniq -c
```

| Piece | What it does |
|---|---|
| `ds=…` | stores the data stream's path in a shell variable, so later commands can write `$ds` |
| `--profile …_profile_stig` | evaluate against the STIG profile, so its values (such as the minimum length 15) apply |
| `$(sed 's/^/--rule …_rule_/' …)` | the shell runs `sed` first and pastes its output in: 22 `--rule` options, one per line of the file |
| `--results accounts-1.xml` | write the machine-readable results here; the next part generates the fix from this file |
| `$ds` | the content to scan with, always the last argument |
| `> /dev/null` | throw away the per-rule lines `oscap` prints; you count results from the file instead |
| `grep -o … \| sort \| uniq -c` | pull out every `<result>` element, sort them, and count each kind |

```show
title: "Scoping a scan to a change"
text: "Step through how --rule narrows a scan to the change ticket."
simplifies: "The profile and the ticket are drawn as two inputs; in the real command the profile is one option and the ticket is 22 --rule options. Counts are measured on the lab."
stage:
  nodes:
    prof: {at: [60, 140], icon: "📋", label: "stig: 473 rules"}
    list: {at: [260, 40], icon: "🎫", label: "accounts.rules: 22"}
    scan: {at: [260, 220], icon: "🔍", label: "oscap --rule ×22"}
    res: {at: [460, 140], icon: "🧾", label: "accounts-1.xml"}
  links:
    - prof-scan
    - list-scan
    - scan-res
simulate:
  - caption: "The STIG profile supplies the values the rules are checked against, such as a minimum password length of 15. On its own it would select 473 rules."
    send: [{from: prof, to: scan, label: "values", color: "#1c7ed6"}]
  - caption: "The ticket's list supplies which rules to check: 22 --rule options. Only these are evaluated."
    send: [{from: list, to: scan, label: "--rule", color: "#1c7ed6"}]
  - caption: "The results file lists every rule in the data stream: the 22 evaluated ones with a real result, and the other 1051 as notselected. 22 + 1051 = 1073, all the rules the content has."
    send: [{from: scan, to: res, label: "22 results", color: "#2b8a3e"}]
  - caption: "Outcome: a results file that holds exactly the ticket's scope. The fix you generate from it in Part 2 can't reach beyond the ticket."
```

**Task 1.** Scan `srv1` for exactly the 22 rules in `/root/accounts.rules` into `/srv/scans/accounts-1.xml`.

### What happened

```text
     22 <result>fail</result>
   1051 <result>notselected</result>
```

Read the two lines as "count, then result". All 22 rules failed: on a fresh install, none of the password-quality and lockout settings is set to the STIG's values. The other 1051 rules show as `notselected`, which is how a results file says "not part of this scan". Together they make 1073, every rule in the content (lesson `baseline-primer`). The scan took about a second, against about 12 seconds for the whole profile.

```quiz
question: "Why scan only the 22 rules, rather than generating fixes from the full STIG scan and deleting what you don't want?"
choices:
  - text: "The results decide what the fix contains, so a scoped scan gives a fix that stays inside the ticket"
    correct: true
    why: "Deleting tasks from a 4000-line file by hand is where mistakes hide."
  - text: "A full scan can't be used to generate fixes"
    why: "It can; you would get fixes for every failed rule, far beyond the ticket."
  - text: "The 22 rules aren't in the full scan"
    why: "They are; the STIG profile selects them all."
```

## Part 2 — The playbook and the script

### Why

A playbook is something you can review like code. A colleague reads it, it goes into version control, and the same file runs on fifty servers. Before it runs anywhere, someone has to read it. Knowing its layout makes that a 10-minute job instead of an afternoon.

### How

`generate fix` needs to know which scan in the results file to use, and asks for it with `--result-id`. A scan is recorded as a `TestResult` element with an id. For a scan of the STIG profile, the id is the profile's id with OpenSCAP's prefix. The first line below shows it; the second line copies it into a shell variable, `id`:

```bash on:srv1
grep -o '<TestResult [^>]*' accounts-1.xml | grep -o 'id="[^"]*"'
id=xccdf_org.open-scap_testresult_xccdf_org.ssgproject.content_profile_stig
oscap xccdf generate fix --fix-type ansible --result-id $id --output /root/fix-accounts.yml accounts-1.xml
oscap xccdf generate fix --fix-type bash --result-id $id --output /root/fix-accounts.sh accounts-1.xml
```

| Option | Meaning |
|---|---|
| `generate fix` | write fixes; don't scan and don't change anything |
| `--fix-type ansible` or `bash` | which of each rule's fixes to collect |
| `--result-id $id` | use the failures of this scan in the file |
| `--output FILE` | where to write the playbook or script |
| `accounts-1.xml` | the results file from Part 1, always last |

Each task is tagged with its rule id, its STIG ID and its controls from the National Institute of Standards and Technology (NIST) Special Publication (SP) 800-53, so `grep -n` can find a rule's tasks.

Then read the playbook. Start with the `vars:` block, then find one rule's tasks, then let Ansible check that the file is well formed:

```bash on:srv1
sed -n '/^  vars:/,/^  tasks:/p' /root/fix-accounts.yml
grep -n 'name: Ensure PAM Enforces Password Requirements - Minimum Length' /root/fix-accounts.yml
ansible-playbook --syntax-check -i localhost, /root/fix-accounts.yml
```

- `sed -n '/A/,/B/p'` prints only the lines from the one matching A to the one matching B: here, the `vars:` block.
- `grep -n` prints matching lines with their line numbers. Each task's `name` is the rule's title, so this finds the tasks of the minimum-length rule. PAM is Pluggable Authentication Modules, the part of Linux that checks passwords.
- `ansible-playbook --syntax-check` reads the playbook and reports errors without running any task. `-i localhost,` gives Ansible its list of hosts on the command line: the trailing comma tells it this is a list of names, not an inventory file.

For the script, `bash -n /root/fix-accounts.sh` does the same job: it reads the script and checks its syntax without running a line.

```show
title: "From results to a playbook"
text: "Step through what generate fix put in /root/fix-accounts.yml, in the order a reviewer reads it."
simplifies: "Four of the vars and one of the 96 tasks are shown; … stands for the start of a long name (var_accounts_passwords_pam_ or var_accounts_). The task's third tag, the rule id, is left out."
scene:
  type: tree
  from: "baseline-scan-remediate, oscap xccdf generate fix (OpenSCAP 1.4.6) on srv1"
  nodes:
    - {id: pb, label: "fix-accounts.yml"}
    - {id: vars, parent: pb, label: "values first (vars:)"}
    - {id: v_deny, parent: vars, label: "…faillock_deny", hidden: true}
    - {id: v_unlock, parent: vars, label: "…faillock_unlock_time", hidden: true}
    - {id: v_minlen, parent: vars, label: "var_password_pam_minlen", hidden: true}
    - {id: v_age, parent: vars, label: "…maximum_age_login_defs", hidden: true}
    - {id: tasks, parent: pb, label: "96 tasks (tasks:)"}
    - {id: t_min, parent: tasks, label: "task: minimum length", hidden: true}
    - {id: t_mod, parent: t_min, label: "removes: lineinfile", hidden: true}
    - {id: t_when, parent: t_min, label: "runs only if (when:)", hidden: true}
    - {id: t_tags, parent: t_min, label: "labels (tags:)", hidden: true}
    - {id: tag_stig, parent: t_tags, label: "DISA-STIG-RHEL-10-600220", hidden: true}
    - {id: tag_nist, parent: t_tags, label: "NIST-800-53-IA-5(1)(a)", hidden: true}
simulate:
  - caption: "generate fix read the 22 failed rules from accounts-1.xml and wrote a playbook of 4378 lines and 96 tasks. Nothing on srv1 has changed yet."
    mark: {pb: {text: "4378 lines", tone: info}, tasks: {text: "22 rules", tone: info}}
  - caption: "The values come first, as playbook variables: the first place a reviewer looks, since a wrong value is wrong in every task that uses it."
    add: [v_deny, v_unlock, v_minlen, v_age]
    mark: {v_deny: {text: "3", tone: info}, v_unlock: {text: "0", tone: warn}, v_minlen: {text: "15", tone: info}, v_age: {text: "60", tone: info}}
  - caption: "unlock_time 0 means a locked account stays locked until an administrator resets it. With deny 3, that includes root."
    mark: {v_unlock: {text: "0: never unlocks", tone: bad}}
  - caption: "Then each rule's tasks. This one removes every minlen line from pwquality.conf.d, so the value in pwquality.conf is the only one."
    add: [t_min, t_mod]
    mark: {t_mod: {text: "minlen lines", tone: info}}
  - caption: "Its when: is the rule's platform, written as Ansible: run only where kernel-core and libpwquality are installed."
    add: [t_when]
    mark: {t_when: {text: "kernel-core libpwquality", tone: muted}}
  - caption: "Its tags carry the STIG ID and the NIST control, so grep can find what one requirement will change."
    add: [t_tags, tag_stig, tag_nist]
    mark: {tag_stig: info, tag_nist: info}
```

**Task 2.** Write the playbook to `/root/fix-accounts.yml` and the script to `/root/fix-accounts.sh` from `accounts-1.xml`. Check the playbook with `--syntax-check` and the script with `bash -n`. Make sure the playbook holds the lockout fix (search for `faillock`) and no SSH fixes.

### What happened

Measured on the lab, the playbook is 4378 lines with 96 tasks. The script is 1273 lines with one block per rule, each starting with a line such as `# BEGIN fix (13 / 22) for '…accounts_password_pam_minlen'`. The playbook's first lines name the profile, the scan's time and the command that made it. Its `vars:` include:

```text
    var_accounts_passwords_pam_faillock_deny: !!str 3
    var_accounts_passwords_pam_faillock_unlock_time: !!str 0
    var_password_pam_minlen: !!str 15
    var_accounts_maximum_age_login_defs: !!str 60
```

Each line is a variable name and the value the STIG profile chose. `!!str` is a tag of YAML (YAML Ain't Markup Language), the format playbooks are written in; it marks the value as text, so `3` is kept exactly as written.

| Variable | Value | In plain words |
|---|---|---|
| `…faillock_deny` | 3 | lock an account after 3 failed passwords in a row |
| `…faillock_unlock_time` | 0 | never unlock it automatically |
| `var_password_pam_minlen` | 15 | passwords need at least 15 characters |
| `…maximum_age_login_defs` | 60 | a password may be used for at most 60 days |

One task of the minimum-length rule:

```text
    - name: Ensure PAM Enforces Password Requirements - Minimum Length - Ensure minlen
        is not set in pwquality.conf.d
      ansible.builtin.lineinfile:
        path: '{{ item.path }}'
        regexp: ^\s*\bminlen\b.*
        state: absent
      with_items: '{{ pwquality_conf_d_files.files }}'
      when:
      - '"kernel-core" in ansible_facts.packages'
      - '"libpwquality" in ansible_facts.packages'
      tags:
      - DISA-STIG-RHEL-10-600220
      - NIST-800-53-IA-5(1)(a)
      - accounts_password_pam_minlen
```

| Field | Meaning here |
|---|---|
| `name` | the rule's title, and what this task does |
| `ansible.builtin.lineinfile` | the module: manage one line in a file |
| `path`, `regexp`, `state: absent` | in the file `path`, remove every line matching `regexp`, here any `minlen` setting |
| `with_items` | repeat the task for each file an earlier task found in `pwquality.conf.d` |
| `when` | run only if both conditions are true; otherwise Ansible skips the task |
| `tags` | the STIG ID, the NIST SP 800-53 control and the SSG rule id |

Read it as a sentence: in every file of `pwquality.conf.d`, remove any `minlen` line, so that the one value in `pwquality.conf` is the only one. The `when:` is the rule's platform from the content, written as Ansible: run only on a system with a kernel package and the password-quality library. That is why the lab image's never-booted `kernel-core` matters. Every module in the playbook is a built-in one (`lineinfile`, `replace`, `command`, `shell` and a few more), so it needs only `ansible-core`.

Two values are worth stopping at. `unlock_time` 0 means, in the words of `faillock.conf(5)`, the access "will not be re-enabled" until an administrator resets it with `faillock`. And the ticket includes `accounts_passwords_pam_faillock_deny_root`, so three wrong passwords lock root too. That is what the STIG asks for. It is also exactly what someone has to know before running this on a server whose only console is remote.

```quiz
question: "Reviewing the playbook, where do you look first to see what it will set?"
choices:
  - text: "The vars: block at the top, which holds the profile's values"
    correct: true
    why: "The tasks use those variables; a wrong value there is wrong everywhere."
  - text: "The last task, which applies everything"
    why: "There is no such task; each rule's tasks change their own files."
  - text: "The tags, which say what each task sets"
    why: "Tags name the rule and its references; the values are in vars."
```

## Part 3 — Apply and prove

### Why

The playbook is reviewed; now it runs. You measure two things. Did the rules pass? And is the playbook **idempotent**: does a second run change nothing? Idempotence is what makes a playbook safe to run again every night. It turns a one-time fix into a way of keeping the setting.

### How

Run the playbook on `srv1` itself, then rescan the same 22 rules:

```bash on:srv1
ansible-playbook -i localhost, -c local /root/fix-accounts.yml | tail -3
oscap xccdf eval --profile xccdf_org.ssgproject.content_profile_stig \
  $(sed 's/^/--rule xccdf_org.ssgproject.content_rule_/' /root/accounts.rules) \
  --results /srv/scans/accounts-2.xml $ds > /dev/null
grep -o '<result>[a-z]*</result>' /srv/scans/accounts-2.xml | sort | uniq -c
grep minlen /etc/security/pwquality.conf
```

- `-i localhost,` names the one host, as in Part 2. `-c local` sets the connection type to local: Ansible runs the tasks on this machine instead of connecting over SSH.
- `| tail -3` keeps only the last lines, where the recap is.
- The scan is Part 1's, writing to `accounts-2.xml` so you keep the "before" file.
- `grep minlen` shows the one setting you can check by eye.

```show
title: "Run, rescan, run again"
text: "Step through proving a playbook: run it, rescan, run it again."
simplifies: "The recap line's padding is squeezed to single spaces. The second run is shown by its changed= count only. The run's one warning, about an empty regular expression in a generated task, is left out."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "baseline-scan-remediate, ansible-core and OpenSCAP 1.4.6 on srv1"}
simulate:
  - caption: "First run, about 25 seconds. 29 tasks changed something on srv1; 127 were skipped by a when: that was false; none failed."
    run:
      cmd: "ansible-playbook -i localhost, -c local /root/fix-accounts.yml | tail -3"
      out: |
        PLAY RECAP *********************************************************************
        localhost : ok=176 changed=29 unreachable=0 failed=0 skipped=127 rescued=0 ignored=0
      hl: {changed=29: warn, failed=0: ok}
  - caption: "The rescan of the same 22 rules: all 22 pass now. The other 1051 rules aren't part of this scan."
    run:
      cmd: "grep -o '<result>[a-z]*</result>' /srv/scans/accounts-2.xml | sort | uniq -c"
      out: "     22 <result>pass</result>\n   1051 <result>notselected</result>"
      hl: {"22 <result>pass</result>": ok}
  - caption: "One setting you can check by eye: the commented-out default is now a real line."
    run:
      cmd: grep minlen /etc/security/pwquality.conf
      out: minlen = 15
      hl: {minlen = 15: ok}
  - caption: "Second run: every task finds its setting already right, so nothing changes. The playbook is idempotent, safe to run again on a schedule."
    run:
      cmd: "ansible-playbook -i localhost, -c local /root/fix-accounts.yml | grep -o 'changed=[0-9]*'"
      out: changed=0
      hl: {changed=0: ok}
```

**Task 3.** Apply the playbook to `srv1` so that all 22 rules pass. Run it a second time and read its recap.

### What happened

Measured on the lab, the first run ends with:

```text
PLAY RECAP *********************************************************************
localhost                  : ok=176  changed=29   unreachable=0    failed=0    skipped=127  rescued=0    ignored=0
```

The recap counts what happened to the tasks on each host, here `localhost`:

| Field | Value | Means |
|---|---|---|
| `ok` | 176 | tasks that ran without error |
| `changed` | 29 | tasks that changed something on `srv1` |
| `unreachable` | 0 | Ansible could reach the host |
| `failed` | 0 | no task failed |
| `skipped` | 127 | tasks that didn't run because a condition said so, such as a `when:` that was false |
| `rescued`, `ignored` | 0 | no error handling was needed |

The run also prints one warning about an empty regular expression in a generated task. It comes from the content, and it doesn't stop the run.

The rescan shows `22 pass`, and `pwquality.conf` now says `minlen = 15` where it said `# minlen = 8`. The second run's recap says `changed=0`: every setting was already as the playbook wants it. The 22 rules are fixed, and running the playbook again does no harm.

```quiz
question: "The second run of the playbook reports changed=0. What does that tell you?"
choices:
  - text: "Every setting it manages is already as it wants, so it can run again on a schedule without side effects"
    correct: true
    why: "That is idempotence; it is what makes a playbook a way of keeping a baseline, not only of reaching it."
  - text: "The second run failed silently"
    why: "failed=0; a task that found its setting already right reports ok, not changed."
  - text: "The fixes were undone"
    why: "The rescan says 22 pass; nothing was undone."
```

## Part 4 — Fixing in place with --remediate

### Why

Sometimes one rule needs fixing on one server, now, and a playbook is more ceremony than the job needs. `--remediate` scans, fixes what failed and checks again, in one command. It is also the riskiest of the three ways, because nobody reads the fix first. So it is worth seeing what it really does.

### How

The X Window System (X11) draws graphical programs on Linux. X11 forwarding lets a program on the server draw on your screen through SSH. A server has no use for it. The image's drop-in file `50-redhat.conf` turns it on.

First look at what `sshd` uses and which file sets it, then let `oscap` fix the one rule:

```bash on:srv1
sshd -T | grep x11forwarding
grep -ri x11forwarding /etc/ssh/sshd_config.d/
oscap xccdf eval --profile xccdf_org.ssgproject.content_profile_stig --remediate \
  --rule xccdf_org.ssgproject.content_rule_sshd_disable_x11_forwarding $ds
```

- `sshd -T` prints every setting `sshd` would use after reading all its files (lab `baseline-scan-fix-by-hand`).
- `grep -ri` searches every file in the folder, ignoring case, so it finds `X11Forwarding` however it is written.
- `--remediate` adds the fixing step to an ordinary scan. With one `--rule`, it scans and fixes only that rule. No `--results` is given, so the outcome appears only on the screen.

```show
title: "What --remediate does"
text: "Step through one rule fixed in place, in the order oscap does it."
simplifies: "This is one rule's shell fix; other rules' fixes change other files, and some do reload their service. The new drop-in's full name is cut."
scene:
  type: lanes
  from: "baseline-scan-remediate, oscap --remediate (OpenSCAP 1.4.6) and OpenSSH on srv1"
  lanes: [{oscap: the scanner}, {files: "SSH config files"}, {sshd: running sshd}]
  slots: [{eval: first check}, {fix: shell fix}, {again: check again}, {res: result}]
  items:
    - {id: o_eval, lane: oscap, at: eval, text: "Result fail"}
    - {id: f_before, lane: files, at: eval, text: "50-redhat.conf: yes"}
    - {id: s_before, lane: sshd, at: eval, text: "x11forwarding yes"}
    - {id: o_fix, lane: oscap, at: fix, text: "Starting Remediation", hidden: true}
    - {id: f_del, lane: files, at: fix, text: "every line deleted", hidden: true}
    - {id: f_new, lane: files, at: again, text: "01-compliance…: no", hidden: true}
    - {id: o_again, lane: oscap, at: again, text: "check passes", hidden: true}
    - {id: o_res, lane: oscap, at: res, text: "Result fixed", hidden: true}
    - {id: s_after, lane: sshd, at: res, text: "not reloaded: still yes", hidden: true}
simulate:
  - caption: "First the rule is evaluated like any scan: the image's 50-redhat.conf turns X11 forwarding on, so it fails. A failure is what starts the fix."
    pins: {now: eval}
    mark: {o_eval: bad, f_before: bad}
  - caption: "The rule's shell fix deletes every X11Forwarding line in sshd_config and all drop-ins, the vendor's too."
    pins: {now: fix}
    add: [o_fix, f_del]
    mark: {f_del: warn}
  - caption: "It writes X11Forwarding no into a new drop-in, and the rule is evaluated again on the edited files. Now they pass."
    pins: {now: again}
    add: [f_new, o_again]
    mark: {f_new: ok, o_again: ok}
  - caption: "oscap records fixed. But the fix only edited files: the running sshd hasn't reloaded and still forwards X11, and the next openssh-server update may put the vendor's line back."
    pins: {now: res}
    add: [o_res, s_after]
    mark: {o_res: ok, s_after: bad}
```

**Task 4.** Fix `sshd_disable_x11_forwarding` with `--remediate`, reload `sshd`, and check that `sshd -T` says `x11forwarding no`. Then find which files the fix changed.

### What happened

```text
--- Starting Evaluation ---
Rule	xccdf_org.ssgproject.content_rule_sshd_disable_x11_forwarding
Result	fail

--- Starting Remediation ---
Rule	xccdf_org.ssgproject.content_rule_sshd_disable_x11_forwarding
Result	fixed
```

The output has two sections. Under **Evaluation**, the rule failed. Under **Remediation**, its fix ran and the second check passed, which `oscap` records as `fixed`.

`grep -ri x11forwarding /etc/ssh` now finds one line, `X11Forwarding no`, in a new file `/etc/ssh/sshd_config.d/01-complianceascode-reinforce-os-defaults.conf`. The line is gone from `50-redhat.conf`. The rule's shell fix (`xmllint` prints it from the data stream) shows why: it deletes the keyword from every drop-in, then writes it into its own file, whose name sorts first.

Two things the fix doesn't tell you. It doesn't reload `sshd`, so the running daemon keeps forwarding X11 until you reload it. And it edited a vendor file, which the next `openssh-server` update may put back. You would only know either by reading the fix, which is the argument for the playbook.

```quiz
question: "After --remediate reports 'fixed' for an sshd rule, what is still left to do?"
choices:
  - text: "Reload sshd, because the fix changed files and the running daemon still uses the old settings"
    correct: true
    why: "This rule's fix doesn't reload; sshd -T reads the files, the daemon reads them only on start or reload."
  - text: "Nothing: fixed means the system is compliant"
    why: "Fixed means the check passes on the files; the running service is another matter."
  - text: "Run the full playbook to record the fix"
    why: "The record is a rescan; the playbook is for the account rules."
```

## Summary

- You scanned only the 22 rules a change ticket approved, let the scanner write the fixes, reviewed them, applied them and proved them with a rescan.
- Fixes come from the content. The scanner can write them as an Ansible playbook, write them as a bash script, or run them in place during the scan.
- Generate fixes from a results file rather than from the whole profile, so that they cover only what failed and stay inside the change.
- Read a generated fix before it runs: the values first, then anything that restarts a service or changes how people log in. Here it locks accounts, root included, after three wrong passwords, with no automatic unlock.
- A second run that changes nothing shows the playbook is idempotent, so it can keep a setting as well as reach it.
- Fixing in place reads as fixed when the files pass the check. It didn't reload the running service, and it edited a vendor file that an update may put back.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Remediation | Changing a system so that a failed rule passes | Concepts for this lab |
| Fix element | Ready-to-run code that a rule carries in the content | Concepts for this lab |
| Playbook | A list of Ansible tasks that can be read, reviewed and run on many hosts | Concepts for this lab |
| Module | The piece of Ansible a task calls, such as one that manages a line in a file | Concepts for this lab |
| Idempotent | Giving the same result whether it is done once or many times | Concepts for this lab |
| Agentless | Working over a temporary SSH connection, with nothing to install on the server first | Concepts for this lab |
| Check mode | Ansible's dry run, which reports what would change without changing it | Concepts for this lab |
| Scope | The rules a change ticket approves, and so the only ones to scan and fix | Part 1 — Scan just the change's scope |
| Recap | Ansible's closing count of what the tasks did on each host | Part 3 — Apply and prove |

## Verify

```console
labctl check baseline-scan-remediate
```

The **Checks** panel runs the same checks.

## Security lens

- A playbook that changes Pluggable Authentication Modules (PAM) can lock everyone out, root included. Keep a root session open while you run it, and test on a server you can reach from a console.
- `--remediate` runs code from the content as root. Trust in the fix is trust in the package: `rpm -V scap-security-guide` checks that the content is the one that was installed.
- Notice it: the playbook's tags make an audit trail. `ansible-playbook --list-tasks --tags DISA-STIG-RHEL-10-600220` lists exactly what a given STIG requirement will change.
- Fixes that edit vendor files fight the package manager. A drop-in of your own that sorts first is the setting that survives updates.

## Further consideration

1. The ticket approved 22 rules, and the playbook also locks root after three failures. Would you run it as generated, change a value and record why, or remove that rule from the ticket? Who decides?
2. A nightly run of this playbook would undo any change someone makes to those 22 settings. When is that what you want, and when would you rather be told than have it undone?
3. The generated playbook went from the scanner to the server with nobody else reading it. The Automation course runs Ansible through lint, check mode and review (`ans-play-testing`, `gitops-primer`). Which of those checks would you want before a fix like this runs on fifty servers?

## Reference

- [OpenSCAP User Manual](https://static.open-scap.org/openscap-1.3/oscap_user_manual.html): generating fixes from results with `--result-id`, `--fix-type ansible|bash`, and `--remediate` (Parts 1, 2 and 4).
- [oscap(8)](https://www.mankier.com/8/oscap): `xccdf generate fix` and `xccdf eval --remediate` options (Parts 2 and 4).
- [ComplianceAsCode content, remediations](https://complianceascode.readthedocs.io/en/latest/manual/developer/06_contributing_with_content.html): how each rule carries its fixes (Concepts).
- [ansible-playbook command line](https://docs.ansible.com/ansible/latest/cli/ansible-playbook.html): `-i` with a comma-separated host list, `-c` connection type, `--syntax-check`, `--list-tasks`, `--tags` (Parts 2 and 3).
- [Ansible documentation, conditionals](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_conditionals.html): `when:`, and tasks skipped when it is false (Parts 2 and 3).
- [Ansible documentation, Glossary](https://docs.ansible.com/ansible/latest/reference_appendices/glossary.html): Idempotency; Check Mode and its limits (Concepts).
- [ansible/ansible on GitHub, first commit](https://github.com/ansible/ansible/commit/f31421576b00f0b167cdbe61217c31c21a41ac02): "Genesis." by Michael DeHaan, 2012-02-23 (Introduction).
- [Red Hat, Red Hat to Acquire IT Automation and DevOps Leader Ansible (16 October 2015)](https://www.redhat.com/en/about/press-releases/red-hat-acquire-it-automation-and-devops-leader-ansible): the agreement to acquire Ansible, Inc., and Ansible's simple, agentless approach (Introduction).
- [Wikipedia, Ansible (software)](https://en.wikipedia.org/wiki/Ansible_(software)): agentless, with temporary connections over SSH (Concepts).
- [NIST SP 800-70 Rev. 5, National Checklist Program for IT Products (May 2026)](https://csrc.nist.gov/pubs/sp/800/70/r5/final), §4.4: backups, test systems, pilot groups and a cooling-off period before an enterprise-wide rollout (Concepts).
- [Ansible documentation, ansible.builtin.lineinfile](https://docs.ansible.com/ansible/latest/collections/ansible/builtin/lineinfile_module.html): the module in the task above (Part 2).
- [YAML 1.2.2 specification](https://yaml.org/spec/1.2.2/): the `!!str` tag (Part 2).
- [bash(1)](https://man7.org/linux/man-pages/man1/bash.1.html): `-n`, read commands without running them (Part 2).
- [faillock.conf(5)](https://man7.org/linux/man-pages/man5/faillock.conf.5.html): `deny`, `unlock_time` and `even_deny_root` (Part 2).
- [login.defs(5)](https://man7.org/linux/man-pages/man5/login.defs.5.html): `PASS_MAX_DAYS`, the maximum password age (Part 2).
- SCAP Security Guide 0.1.82 on `srv1`: the fixes and values in the data stream; the playbook's size, recap and timings measured on the lab (Parts 1 to 4).
