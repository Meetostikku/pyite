# Mandatory access control with AppArmor

## Introduction

**What AppArmor is, and the problem it solves.** AppArmor is a mandatory access control (MAC) system for Linux: a set of rules, written by the administrator and enforced by the kernel, that hold a program to a list of what it may touch, even when it runs as root. It is the MAC system Debian switches on by default. The primer `hardening-primer` set out why such rules exist next to the owners and permission bits; this lab is about one program at a time.

Crispin Cowan and his colleagues described the trouble in 2000. Server programs keep turning out to have flaws, and whoever takes over a trusted program gets everything it was trusted with. Their answer was an old rule, **least privilege** (give each part only what its job needs), applied to programs instead of users ([Cowan et al., 2000](https://www.usenix.org/legacy/publications/library/proceedings/lisa2000/full_papers/cowan/cowan.pdf)). They called the system SubDomain. AppArmor is its later name.

**Where it came from.** The authors of the 2000 paper worked at WireX Communications, the Oregon Graduate Institute, Georgia Tech and the University of Maryland ([Cowan et al., 2000](https://www.usenix.org/legacy/publications/library/proceedings/lisa2000/full_papers/cowan/cowan.pdf)).

WireX was founded in 1998 to sell SubDomain and other security additions to Linux, and shipped them in its own distribution, Immunix. Novell bought the company in May 2005, renamed SubDomain to AppArmor, and began cleaning up the code for the main Linux kernel. Novell laid off most of the team in October 2007, and Canonical, the company behind Ubuntu, picked the work up in May 2009. The core of AppArmor was accepted for Linux 2.6.36 ([AppArmor project, "History of AppArmor"](https://apparmor.net/about/history/)), released on 20 October 2010 ([Kernel Newbies](https://kernelnewbies.org/Linux_2_6_36)), a little over five years after the purchase.

Part of the delay was an argument about whether a path is a safe way to name a file. Part 3 comes back to it.

**Where this lab fits.** This lab comes after the Secure Shell (SSH) and crypto series of the module that `hardening-primer` opens. It puts the primer's mandatory access control to work on `srv1`. The reading `hardening-reading-selinux` then explains SELinux, the label-based system Red Hat uses, and `hardening-selinux-guest` runs it live. `hardening-troubleshooting` comes back to an AppArmor profile that refuses a job.

## Before you start

- `hardening-primer`: discretionary against mandatory access control, and least privilege.
- `users-permissions-modes` (module 26): owners, groups and the permission bits; root skips them.
- `users-accounts-passwd-shadow`: what `/etc/shadow` holds, and why only root may read it.
- **systemd services**: what a unit file is, how to start a unit, and how to read its log lines in the journal (Part 4).
- **The shell**: variables, pipes, and editing a file with nano. The longer commands are explained piece by piece.

## Scenario

Every night at 02:00 a small job on `srv1`, `sales-report`, adds up the day's sales. It reads the comma-separated values (CSV) files in `/srv/data` and writes the totals to `/srv/reports/daily.txt`.

The job runs as root. So a bug in it, or someone who slips a command into it, could read or change anything on the server. MAC can hold even root to a list of what it may touch.

In this lab you give the job an AppArmor profile. You build the profile from what the job really does, switch it on, and watch root inside the job being refused anything the profile doesn't list.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server that runs the report job | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN); this lab doesn't use it | `eth1` `192.168.1.20/24` |

Open a terminal on `srv1` from the topology; you are `root`.

**What's real here.** AppArmor, its tools (`aa-status`, `aa-complain`, `aa-enforce`, `apparmor_parser`, `aa-exec`), the profile rules, the two modes and the log lines are all the real thing, enforced by a real Linux kernel. What differs is *where* the profiles live:

- `srv1` is a container. It has no kernel of its own; it shares the kernel of the PYITE virtual machine (VM) with every other lab node.
- So `srv1` loads its profiles into a separate box in that kernel, its own **policy namespace**, which is removed when the lab stops. This keeps your profiles away from the VM's own programs.
- One effect you will see: on a real server a profile switches on by itself whenever its program starts. Here you start the program inside the profile yourself, with `aa-exec`.
- The VM's kernel also sets two limits you'll work around: its log is shared by all labs, and it prints only so many messages at a time.

Concepts explains each of these. The animated cards are drawings, not captures.

## Concepts for this lab

### A profile: a list of what one program may do

The primer `hardening-primer` set out the idea in two halves:

- **Discretionary access control (DAC)** is the owners and permission bits of module 26. Each file's owner sets them, and root skips them.
- **MAC** is a policy the administrator writes and the kernel enforces, root or not.

AppArmor is the MAC system Debian switches on by default. Its policy is a set of **profiles**, one per program. Each profile is a list of rules saying what that program may do (apparmor.d(5)):

```text
profile sales-report /usr/local/bin/sales-report {
  include <abstractions/base>
  /srv/data/*.csv r,
  /srv/reports/daily.txt rw,
  /usr/bin/sort ix,
}
```

Read it line by line:

- `profile sales-report /usr/local/bin/sales-report {` names the profile, `sales-report`, and the program it is for.
- `include <abstractions/base>` pulls in the rules nearly every program needs, such as reading the shared libraries.
- Each **file rule** is a path, then its permissions, then a comma. In a path, `*` matches any name in one folder, and `**` any name at any depth.
- Anything the profile doesn't list is refused.

The permissions you'll use:

| Letter | Allows |
|---|---|
| `r` | read |
| `w` | write |
| `a` | append |
| `m` | map the file into memory as program code |
| `ix` | for a program: run it, and keep it inside this same profile ("inherit") |

### Why the list belongs to the program

Owners and permission bits answer the question "who is asking?". For a service that question doesn't help much. The night job is root, and so is every other job that runs as root, although each needs only a handful of files.

SubDomain's authors compared it with giving each program a user account of its own. Such an account can still open every file that everybody may read, so to know what the program can reach, an administrator has to think about the whole file system. A profile is a short list, and it says what the program gets.

The design has two more properties worth knowing:

- **It only takes away.** An access must pass the ordinary permissions first and the profile second. Adding a profile to a program that had none can break it, but it can't give the program more than it had.
- **It covers only what you listed.** A program without a profile runs with the ordinary permissions alone. That keeps AppArmor easy to adopt one program at a time, and it leaves the choice of programs to you.

### Two modes

A profile is loaded in one of two modes (apparmor(7)):

- **enforce:** anything not listed is refused, and each refusal is logged as `apparmor="DENIED"`.
- **complain** (or learning): nothing is refused, but every access the profile doesn't list is logged as `apparmor="ALLOWED"`.

Complain mode is how you find out what a program needs before you enforce. It protects nothing while it's on.

The mode exists because writing the list from memory rarely works. A program opens files nobody thinks of, and a list that is one file short breaks the program. SubDomain's authors already worked the way you will in Part 2: start with an empty list, run the program, read the complaints in the system log, and add what belongs there ([Cowan et al., 2000](https://www.usenix.org/legacy/publications/library/proceedings/lisa2000/full_papers/cowan/cowan.pdf)). The price is a time when the program runs unprotected, so keep that time short and use it where nobody hostile can reach the program.

Three commands load and switch profiles:

- `aa-complain FILE` adds `flags=(complain)` to the profile in that file, and loads it.
- `aa-enforce FILE` removes the flag, and loads it.
- `apparmor_parser -r FILE` loads (replaces) a profile as the file stands. Use it after each edit.

### Where AppArmor lives, and why this lab is different

**On a real server.** The policy in force lives in the **kernel**. The files in `/etc/apparmor.d` are only its source. At boot, `apparmor.service` loads every profile in `/etc/apparmor.d` into the kernel. A profile then **attaches by path**: whenever anything starts `/usr/local/bin/sales-report`, the kernel puts that program under the profile that names that path.

This split has two consequences on a real server. Editing a profile's file changes nothing until you load it. And a profile takes hold when a program *starts*. A program that was already running unconfined stays that way until you restart it, but one that already runs under a profile gets the new version the moment you replace it ([apparmor(7)](https://manpages.debian.org/trixie/apparmor/apparmor.7.en.html)). So a service needs a restart after its first profile, and none after later edits.

**In this lab.** Your lab nodes are containers, and every container shares one kernel: the kernel of the PYITE VM they run in. If `srv1` loaded its profiles the way a server does, they would sit next to the VM's own profiles and could confine the VM's programs too. So in this lab:

- At start, `srv1` makes its own **policy namespace** in the VM's kernel, named `pyite-nf-hardening-mac-srv1`. Think of it as a separate box of profiles. `pyite-apparmor.service` makes it, and points `apparmor_parser`, `aa-complain` and `aa-enforce` at that box (`namespace=` in `/etc/apparmor/parser.conf`).
- The namespace, with every profile in it, lives in the VM's kernel and **is removed when the lab stops**. The VM's own profiles and its main (root) namespace are never touched.
- A profile in a child namespace confines only processes put into that namespace, so attachment by path doesn't happen for programs you start normally. You start a program confined with **`aa-exec`**, naming the namespace and the profile. Part 4 does the same in a systemd unit.

Everything else, the rules, the modes, the log lines, is the same as on a real server.

## Part 1 — AppArmor on srv1

### The idea

Before you add a profile, look at what is loaded already, and find the box where your own will go.

### See it

`aa-status` lists the policy loaded in the kernel; `| head -n 5` keeps its first five lines:

```bash on:srv1
aa-status | head -n 5
```

```text
apparmor module is loaded.
119 profiles are loaded.
25 profiles are in enforce mode.
   /usr/bin/man
   /usr/lib/snapd/snap-confine
```

Line by line: AppArmor is active in the kernel; 119 profiles are loaded in all; 25 of them are in enforce mode; and the list of those 25 begins.

None of these are `srv1`'s. `aa-status` reads the **whole kernel's** policy, so it shows the VM's profiles:

- `/usr/bin/man` belongs to the VM's manual reader.
- Further down the list is `docker-default`, the profile Docker loads for containers.
- A profile in a lab namespace shows with the namespace in front, such as `:pyite-nf-hardening-mac-srv1:sales-report`.

Your counts will differ. Inside `srv1`, `/etc/apparmor.d` holds Debian's own profile files too. But `apparmor.service` is disabled here, so none of them is loaded from the node.

Now `srv1`'s namespace:

```bash on:srv1
cat /run/pyite-apparmor.env
ls /sys/kernel/security/apparmor/policy/namespaces/
tail -n 1 /etc/apparmor/parser.conf
cat /proc/self/attr/current
```

```text
AA_NS=pyite-nf-hardening-mac-srv1
pyite-nf-hardening-mac-srv1
namespace=pyite-nf-hardening-mac-srv1
unconfined
```

Each command printed one line:

| Command | Printed | Meaning |
|---|---|---|
| `cat /run/pyite-apparmor.env` | `AA_NS=…` | the namespace's name, saved as a setting the shell and systemd can read |
| `ls …/policy/namespaces/` | `pyite-nf-hardening-mac-srv1` | the namespaces the kernel holds below the root one |
| `tail -n 1 /etc/apparmor/parser.conf` | `namespace=…` | the last line of the tools' settings: load profiles into this namespace |
| `cat /proc/self/attr/current` | `unconfined` | the profile of the process asking: your shell has none |

`/sys/kernel/security` is the kernel's security file system. Every namespace, and every profile loaded in it, is a folder there. If another lab with an AppArmor namespace is running, its node's namespace is listed too.

**Predict.** `ls /sys/kernel/security/apparmor/policy/namespaces/$AA_NS/profiles/` lists the profiles in your namespace. What will it show now?

```show
title: "One kernel, many policy namespaces"
text: "Step through where a profile goes when srv1 loads it, and what happens when the lab stops. A line joins a box to what it holds; srv1's line is the one it manages its box through."
simplifies: "One VM profile, /usr/bin/man, is drawn; the VM holds over a hundred, and other labs' namespaces are left out. The kernel's own checks are not shown."
stage:
  nodes:
    kernel: {at: [260, 40], kind: server, label: "the VM's kernel"}
    root: {at: [80, 160], icon: "📦", label: "root namespace"}
    man: {at: [80, 270], icon: "📄", label: "/usr/bin/man"}
    srv1ns: {at: [300, 160], icon: "📦", label: "srv1's namespace"}
    prof: {at: [300, 270], icon: "📄", label: "sales-report"}
    srv1: {at: [520, 160], kind: host, label: "srv1"}
  links:
    - kernel-root
    - root-man
    - kernel-srv1ns
    - srv1ns-prof
    - srv1-srv1ns
tables:
  "policy in the kernel":
    columns: [namespace, profiles, "touched by srv1?"]
    rows:
      - ["root (the VM's)", "/usr/bin/man, docker-default, …", "no"]
simulate:
  - caption: "At srv1's start, pyite-apparmor.service makes a child namespace named after the container, and writes its name into parser.conf and /run/pyite-apparmor.env."
    send: [{from: srv1, to: srv1ns, label: "mkdir namespace", color: "#1c7ed6"}]
    tables: {"policy in the kernel": {set: [["root (the VM's)", "/usr/bin/man, docker-default, …", "no"], ["pyite-nf-hardening-mac-srv1", "(none)", "yes"]]}}
  - caption: "apparmor_parser -r on srv1 loads sales-report into that namespace, never into the root one."
    send: [{from: srv1ns, to: prof, label: "load", color: "#2b8a3e"}]
    tables: {"policy in the kernel": {set: [["root (the VM's)", "/usr/bin/man, docker-default, …", "no"], ["pyite-nf-hardening-mac-srv1", "sales-report", "yes"]]}}
  - caption: "aa-status reads the whole kernel, so it lists both namespaces' profiles."
    send: [{from: kernel, to: root, label: "list", color: "#868e96"}, {from: kernel, to: srv1ns, label: "list", color: "#868e96"}]
  - caption: "When the lab stops, the namespace and every profile in it are removed: by pyite-apparmor.service as srv1 shuts down, and by labctl stop for any node that is already gone. The root namespace is exactly as it was, so the VM's programs were never affected."
    send: [{from: srv1, to: srv1ns, label: "remove", color: "#e8590c"}]
    tables: {"policy in the kernel": {del: ["pyite-nf-hardening-mac-srv1"]}}
    ports: {srv1ns:srv1: {text: "removed", tone: warn}}
```

**Task 1.** Write the name of `srv1`'s own policy namespace into `/root/answers/namespace`:

```bash on:srv1
. /run/pyite-apparmor.env
ls /sys/kernel/security/apparmor/policy/namespaces/$AA_NS/profiles/
echo "$AA_NS" > /root/answers/namespace
```

- `. /run/pyite-apparmor.env`: the `.` command reads the file into your current shell, so its line `AA_NS=…` sets the shell variable `AA_NS`.
- `ls …/$AA_NS/profiles/`: lists the profiles loaded in your namespace.
- `echo "$AA_NS" > …`: writes the name into the answer file.

### What happened

The `profiles` folder was empty: the namespace exists, but nothing is loaded in it yet.

`AA_NS` is used by the rest of this lab. A new terminal doesn't have it, so run `. /run/pyite-apparmor.env` again there. `pyite-apparmor name` prints the same name.

Why is a separate namespace a safe place to practice? Its door opens one way. A program started inside a namespace can't leave it, while the namespace above can usually still see what confines it ([aa-exec(1)](https://manpages.debian.org/trixie/apparmor/aa-exec.1.en.html)). That fits what you just saw: a listing of the whole kernel's policy can show your profiles, with the namespace's name in front.

```quiz
question: "aa-status on srv1 lists /usr/bin/man in enforce mode. Whose profile is it?"
choices:
  - text: "The VM's: aa-status shows the whole kernel's policy, and srv1 shares that kernel"
    correct: true
    why: "Policy lives in the kernel, and every lab node runs on the VM's one kernel."
  - text: "srv1's, loaded from /etc/apparmor.d at the node's start"
    why: "apparmor.service is disabled in the node; srv1's own profiles go into its namespace and show as :pyite-…:name."
  - text: "Nobody's: aa-status lists profile files on disk"
    why: "It lists what is loaded in the kernel, not files."
```

## Part 2 — Learning what the job needs, in complain mode

### The idea

You could read the script and guess its rules, but you'd miss some: the programs it runs, and the files those programs read.

Complain mode lets the job run normally while the kernel writes down every access the profile doesn't cover. The loop is:

1. Run the job.
2. Turn each new log line into a rule.
3. Reload the profile and run again.
4. Stop when a run logs nothing.

### How

`/etc/apparmor.d/usr.local.bin.sales-report` holds a profile with only `include <abstractions/base>`. Read the job and the profile first:

```bash on:srv1
cat /usr/local/bin/sales-report
cat /etc/apparmor.d/usr.local.bin.sales-report
```

**Where the log lines go.** They go to the kernel log. With no audit daemon (the service that collects security records) running, the kernel prints them to its message buffer (apparmor(7)), which `dmesg` reads; `journalctl -k` shows them too. That buffer is the **VM's**, shared by every lab, so always filter it by your namespace.

**Two limits in this lab,** both measured on `srv1`:

- **A rate limit.** The kernel prints at most 10 messages every 5 seconds (`/proc/sys/kernel/printk_ratelimit` is `5`, `printk_ratelimit_burst` is `10`).
  - Beyond that it drops them and says so, for example `kauditd_printk_skb: 188 callbacks suppressed`.
  - apparmor(7) suggests turning the limit off, but it's the VM's setting. So here you run the job a few times, 5 seconds apart, instead.
- **No helper.** `aa-logprof` is the tool that turns these lines into rules for you.
  - Here it looks for `/var/log/syslog` and stops with `Can't find system log "/var/log/syslog"`. Given a saved log, `aa-logprof -f FILE`, it reads the lines and asks about each rule.
  - This lab does the loop by hand, so you see every step.

Remember the first limit whenever you read a kernel log, in this lab or not: a missing line doesn't prove that nothing happened. The manual says rate limiting can lose audit messages, and that even with it turned off the kernel's message buffer may overflow and lose some ([apparmor(7)](https://manpages.debian.org/trixie/apparmor/apparmor.7.en.html)). Running the job again until a run logs nothing is what makes the result trustworthy.

**A helper of your own.** This short shell function prints the fields that matter from the kernel log lines of the last 10 seconds, once each:

```bash on:srv1
aalog() { dmesg --since "${1:--10sec}" | grep "$AA_NS" | grep -E 'ALLOWED|DENIED' | sed -E 's/.*apparmor="([A-Z]+)" operation="([a-z_]+)".* profile="([^"]*)" name="([^"]*)".* requested_mask="([a-z]*)".*/\1 \2 \3 \4 \5/' | sort -u; }
```

It is a pipeline; each stage hands its lines to the next:

| Stage | What it does |
|---|---|
| `dmesg --since "${1:--10sec}"` | kernel messages from the last 10 seconds, or from the time you give it (`aalog -1min` looks a minute back) |
| `grep "$AA_NS"` | keeps only lines that name your namespace |
| `grep -E 'ALLOWED\|DENIED'` | keeps only AppArmor's verdicts |
| `sed -E 's/…/\1 \2 \3 \4 \5/'` | cuts each line down to five fields, picked out by the five bracketed patterns |
| `sort -u` | sorts the lines and drops repeats |

Each line it prints has five fields, in this order:

1. what AppArmor did: `ALLOWED` or `DENIED`;
2. the operation, such as `open` or `exec`;
3. the profile;
4. the path;
5. the access asked for: `r` read, `w` write, `c` create, `x` run, `m` map as code.

**Predict.** The job reads two CSV files and writes one report. Which other things will the log say it touched?

**Task 2.** Load the profile in complain mode and run the job inside it. Then, round by round: read `aalog`, add a rule for each line, reload, wait 5 seconds and run again. Stop when a run prints nothing:

```bash on:srv1
aa-complain /etc/apparmor.d/usr.local.bin.sales-report
aa-exec -n "$AA_NS" -p sales-report -- /usr/local/bin/sales-report
aalog
nano /etc/apparmor.d/usr.local.bin.sales-report
apparmor_parser -r /etc/apparmor.d/usr.local.bin.sales-report
```

| Command | What it does |
|---|---|
| `aa-complain FILE` | puts the profile in complain mode and loads it |
| `aa-exec -n "$AA_NS" -p sales-report -- PROGRAM` | runs the program confined: `-n` names the namespace, `-p` the profile, and `--` ends `aa-exec`'s own options so everything after it is the program and its arguments |
| `aalog` | your helper: the new log lines |
| `nano FILE` | edit the profile; add one rule per line, inside the `{ }`, each ending in a comma |
| `apparmor_parser -r FILE` | reload the edited profile |

### What happened

`aa-complain` added `flags=(complain)` to the `profile` line and loaded the profile. The job ran as usual, since complain mode refuses nothing. The first round on `srv1`:

```text
ALLOWED exec sales-report /usr/bin/cat x
ALLOWED exec sales-report /usr/bin/mawk x
ALLOWED file_mmap sales-report//null-/usr/bin/cat /usr/bin/cat rm
ALLOWED file_mmap sales-report//null-/usr/bin/cat /usr/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1 rm
ALLOWED file_mmap sales-report//null-/usr/bin/mawk /usr/bin/mawk rm
ALLOWED mknod sales-report /srv/reports/daily.txt c
ALLOWED open sales-report /etc/sales-report.conf r
ALLOWED open sales-report /srv/data/ r
ALLOWED open sales-report /usr/local/bin/sales-report r
ALLOWED open sales-report//null-/usr/bin/cat /etc/ld.so.cache r
```

Take the first line as an example: in complain mode AppArmor `ALLOWED` an `exec` by the profile `sales-report` of the program `/usr/bin/cat`, which asked for `x` (run).

**Ten lines, and no more.** That is the rate limit's burst of 10; the rest were dropped, which is why you go round several times.

Some lines need a word of explanation:

- **The script itself, `r`.** The shell opens the script to read it, and apparmor.d(5) says shell scripts need read access.
- **`mawk`, not `awk`.** AppArmor judges the real file, after following the links `/usr/bin/awk` → `/etc/alternatives/awk` → `/usr/bin/mawk`.
- **`//null-` profiles.** A `//null-` profile is the learning child of a program started without an exec rule. You don't write rules for its lines: you add `ix` for the program, and they go away.
- **`mknod … c` on the report.** The job creates the file. `w` covers creating it.

**Why every started program needs a decision.** Suppose a profile confined the job but not the programs it starts. Anyone who controlled the job could have another program do the reading for them, and the list would be worth nothing. So a child has to be covered too, and in SubDomain it inherited its parent's limits unless the profile said otherwise, to stop exactly this kind of escape ([Cowan et al., 2000](https://www.usenix.org/legacy/publications/library/proceedings/lisa2000/full_papers/cowan/cowan.pdf)). Inheriting suits small tools that should do for the job only what the job itself may do.

<details class="deeper"><summary>Going deeper: other ways to start a program</summary>

Inheriting has a cost. Everything a child needs must be added to the parent's list, so a job that starts one big program ends up with a big list. AppArmor therefore offers other choices for each program a profile may run:

- **A profile of its own.** The child switches to the profile written for it. This suits a program that needs different things from its parent, such as a mail sender started by a web application.
- **A child profile.** Like the first, but the list is written inside the parent's profile and applies only when the parent starts the program.
- **No profile at all.** The child runs unconfined. The manual keeps this for very special cases and says a profile that uses it provides negligible security.

When a child leaves its parent's profile, there is one more thing to think about. Environment variables set by the parent can influence how the child runs, so each of these three choices has a form that cleans the environment. Inheriting has no such form, presumably because the privileges don't change (the lesson's own reading; [apparmor.d(5)](https://manpages.debian.org/trixie/apparmor/apparmor.d.5.en.html)).

</details>

So round 1 gave six rules: the script and its settings file `r`, `/srv/data/ r`, `cat` and `mawk` `ix`, and the report `w`.

**Later rounds.** Round 2 showed only `exec … /usr/bin/sort` (with its `null-` lines). Round 3 showed `exec … /usr/bin/wc`, reads of `/srv/data/north.csv` and `south.csv` under `sales-report` itself (`cat` now runs inside the profile), and `open … /srv/reports/daily.txt r`. Rounds 4 and 5 printed nothing. The finished rules:

```text
  /usr/local/bin/sales-report r,
  /etc/sales-report.conf r,
  /usr/bin/cat ix,
  /usr/bin/mawk ix,
  /usr/bin/sort ix,
  /usr/bin/wc ix,
  /srv/data/ r,
  /srv/data/*.csv r,
  /srv/reports/daily.txt rw,
```

Nine rules. Two choices in them:

- `/srv/data/*.csv` instead of the two names, so tomorrow's third shop is covered too.
- `rw` on the report, because the job counts the lines of the report it just wrote (`wc -l < "$REPORT"`).

Your rounds may split differently; the end is the same. Complain mode records only what a run did. Code the run didn't take, the `--debug` option and the empty `LOG=` setting, left no line.

```show
title: "Complain mode: the job runs, the kernel takes notes"
text: "Step through Task 2's first round on srv1: the job runs in complain mode, and aalog prints what the kernel noted."
simplifies: "Output printed in this lab's README, one path cut (…): round 1 only, ten lines because of the kernel's rate limit; rounds 2 to 5 are told in the captions."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "hardening-mac Task 2 on srv1, round 1 (printed in this README)"}
simulate:
  - caption: "Every line says ALLOWED: complain mode refuses nothing, so the job ran as usual, and the kernel noted each access no rule covered. The first: profile sales-report ran (exec) /usr/bin/cat, asking for x."
    run:
      cmd: aalog
      out: |
        ALLOWED exec sales-report /usr/bin/cat x
        ALLOWED exec sales-report /usr/bin/mawk x
        ALLOWED file_mmap sales-report//null-/usr/bin/cat /usr/bin/cat rm
        ALLOWED file_mmap sales-report//null-/usr/bin/cat /usr/lib/aarch64-linux-gnu/ld-linux-aarch64… rm
        ALLOWED file_mmap sales-report//null-/usr/bin/mawk /usr/bin/mawk rm
        ALLOWED mknod sales-report /srv/reports/daily.txt c
        ALLOWED open sales-report /etc/sales-report.conf r
        ALLOWED open sales-report /srv/data/ r
        ALLOWED open sales-report /usr/local/bin/sales-report r
        ALLOWED open sales-report//null-/usr/bin/cat /etc/ld.so.cache r
      hl: {"exec sales-report /usr/bin/cat x": info, "exec sales-report /usr/bin/mawk x": info}
  - caption: "The //null- lines come from programs started without an exec rule; an ix rule for cat and mawk makes them go away. awk shows up as mawk: AppArmor judges the real file, after following the links."
  - caption: "So round 1 gives six rules: the script and its settings file r, /srv/data/ r, cat and mawk ix, and the report w, which covers mknod's c."
  - caption: "Round 2 shows sort, round 3 wc, the two CSV files and a read of the report. Rounds 4 and 5 print nothing: nine rules cover everything a run did. Code the run didn't take, such as --debug, left no line."
```

```quiz
question: "In complain mode the log shows ALLOWED open /etc/shadow r for the job. What should you do?"
choices:
  - text: "Ask why the job reads it, and leave it out of the profile unless the job truly needs it"
    correct: true
    why: "Complain mode records what happened, including what shouldn't; apparmor(7) warns against adding logged accesses blindly."
  - text: "Add /etc/shadow r, since complain mode lists what the job needs"
    why: "It lists what the job did. A job tricked into reading the password hashes would be logged the same way."
  - text: "Nothing: complain mode already blocked it"
    why: "Complain mode blocks nothing; it only logs."
```

## Part 3 — Enforce mode: root, refused

### The idea

`/etc/shadow` holds the password hashes. Its mode is `rw-r-----`, its owner root, its group shadow. DAC lets root read it anyway, because root skips the permission bits.

The job has a `--debug` option, left in by its vendor, that reads the file's first line "to prove it runs as root". Nothing in DAC can stop root doing that. A profile in enforce mode can.

**Predict.** In enforce mode, will `sales-report --debug` started straight from the shell, without `aa-exec`, be refused?

**Task 3.** Enforce the profile. Check that the job still works under it and that `--debug` is refused, and compare with the job started unconfined:

```bash on:srv1
aa-enforce /etc/apparmor.d/usr.local.bin.sales-report
cat /sys/kernel/security/apparmor/policy/namespaces/$AA_NS/profiles/*/mode
aa-exec -n "$AA_NS" -p sales-report -- /usr/local/bin/sales-report
aa-exec -n "$AA_NS" -p sales-report -- /usr/local/bin/sales-report --debug
/usr/local/bin/sales-report --debug
aalog | grep DENIED
```

In order: switch to enforce mode; read the mode the kernel now holds for each profile in your namespace; run the job confined; run `--debug` confined; run `--debug` unconfined; show only the refusals.

### What happened

```text
Setting /etc/apparmor.d/usr.local.bin.sales-report to enforce mode.
enforce
sales-report: 2 shops summed into /srv/reports/daily.txt
/usr/local/bin/sales-report: 7: cannot open /etc/shadow: Permission denied
debug: /etc/shadow starts with root
DENIED open sales-report /etc/shadow r
```

Line by line:

| Output | From | Meaning |
|---|---|---|
| `Setting … to enforce mode.` | `aa-enforce` | the profile is reloaded without the complain flag |
| `enforce` | the `mode` file | the kernel confirms the mode |
| `sales-report: 2 shops summed …` | the confined job | the job did its work: the profile covers it |
| `…sales-report: 7: cannot open /etc/shadow: Permission denied` | confined `--debug` | the shell reports the script's name, the line of the script that failed (line 7 reads `/etc/shadow`), and the error |
| `debug: /etc/shadow starts with root` | unconfined `--debug` | the same command, as the same root, read the file |
| `DENIED open sales-report /etc/shadow r` | `aalog` | the kernel's record of the refusal: profile, path, access |

**Why the unconfined run got through.** In this lab nothing attaches the profile by path (Concepts), so a program you start normally is unconfined. On a real server the profile would attach to `/usr/local/bin/sales-report` however it was started.

**Where to look when root is refused.** Had the denial been a permission bit, `ls -l` would show it. An AppArmor denial shows only in the kernel log. That is why the log is the first place to look when root gets `Permission denied`.

**Why the program isn't told more.** The script got the same error it would get from a wrong permission bit. SubDomain was designed that way: the refused call fails as if the file's permissions had said no, and the kernel writes a separate log entry with the details ([Cowan et al., 2000](https://www.usenix.org/legacy/publications/library/proceedings/lisa2000/full_papers/cowan/cowan.pdf)). The gain is that programs written long before AppArmor need no change, because they already know what to do with this error. The cost lands on you: the message on the screen can't tell you which of the two checks refused.

<details class="deeper"><summary>Going deeper: is a path a safe way to name a file?</summary>

This question held up AppArmor's way into the kernel. A path is a name for a file, not the file itself, and one file can have several names. If an attacker could give the password file a second name, a rule about the first name might not apply. Stephen Smalley, a developer of SELinux (Security-Enhanced Linux), called the approach technically unsound in April 2006, while a decision on merging AppArmor was still open ([LWN, "The AppArmor debate begins"](https://lwn.net/Articles/181508/)).

The other side answered that people and programs find files by path. A program that wants account information opens the well-known path and doesn't care what is behind it. Linus Torvalds was among those who saw it this way. The gap can also be closed from the other end, by controlling who may create a second name ([LWN, "Kernel Summit 2006: Security"](https://lwn.net/Articles/191737/)). AppArmor's profiles do have rules for that: making a hard link, a second name for the same file, needs its own permission ([apparmor.d(5)](https://manpages.debian.org/trixie/apparmor/apparmor.d.5.en.html)).

For this lab's job, the profile names a few exact paths and gives no permission to make links. The next lesson, on SELinux, shows the system that puts a label on the file instead.

</details>

`aa-status --filter.profiles=":$AA_NS:.*"` lists just your namespace. It may also list `sales-report//null-…` children in complain mode, left from Part 2's learning runs. They confine nothing now that every program has an `ix` rule, and they go with the namespace.

```show
title: "DAC says yes to root; the profile says no"
text: "Step through Task 3 on srv1: the profile enforced, the job confined, then --debug, which reads /etc/shadow, confined and unconfined."
simplifies: "Output printed in this lab's README."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "hardening-mac Task 3 on srv1 (printed in this README)"}
simulate:
  - caption: "aa-enforce reloads the profile without the complain flag, and the kernel's mode file confirms it."
    run:
      cmd: aa-enforce /etc/apparmor.d/usr.local.bin.sales-report; cat …/profiles/*/mode
      out: |
        Setting /etc/apparmor.d/usr.local.bin.sales-report to enforce mode.
        enforce
      hl: {"enforce": ok}
  - caption: "The job, confined, does its work: the nine rules cover it."
    run:
      cmd: aa-exec -n "$AA_NS" -p sales-report -- /usr/local/bin/sales-report
      out: "sales-report: 2 shops summed into /srv/reports/daily.txt"
      hl: {"2 shops summed": ok}
  - caption: "Confined, --debug runs as root and DAC would let root read /etc/shadow. No rule in the profile lists it, so the open fails: Permission denied, at line 7 of the script."
    run:
      cmd: aa-exec -n "$AA_NS" -p sales-report -- /usr/local/bin/sales-report --debug
      out: "/usr/local/bin/sales-report: 7: cannot open /etc/shadow: Permission denied"
      hl: {"Permission denied": bad}
  - caption: "Started straight from the shell, the same root command is unconfined: nothing attaches the profile by path in this lab, so it reads the file."
    run:
      cmd: /usr/local/bin/sales-report --debug
      out: "debug: /etc/shadow starts with root"
      hl: {"starts with root": warn}
  - caption: "Only the kernel log tells you why root was refused: ls -l shows nothing wrong. The DENIED line names the profile, the path and the access."
    run:
      cmd: aalog | grep DENIED
      out: DENIED open sales-report /etc/shadow r
      hl: {"DENIED": bad, "/etc/shadow": info}
```

```quiz
question: "A process running as root gets Permission denied opening a file whose mode is rw-r--r--. What is the most likely cause?"
choices:
  - text: "A MAC policy, such as an AppArmor profile, refuses it; the kernel log has the DENIED line"
    correct: true
    why: "Root skips the permission bits, so a refusal for root points at another check, and AppArmor logs each one."
  - text: "The mode is wrong; chmod 644 fixes it"
    why: "The mode already allows reading, and root doesn't need it to."
  - text: "Root can't read files owned by other users"
    why: "Root reads any file DAC-wise; that is why MAC exists."
```

## Part 4 — Confining the service

### The idea

Nobody runs the job by hand at 02:00: systemd does, through `sales-report.service`. A profile only helps if the service starts the job inside it.

Jobs also change. When the job's needs grow, the profile must grow by exactly that much, and no more.

### How

The unit's `ExecStart=` runs `/usr/local/bin/sales-report` directly, unconfined. A few lines change that (systemd.exec(5), systemd.service(5), aa-exec(1)):

| Line | Section | What it does |
|---|---|---|
| `Requires=pyite-apparmor.service` | `[Unit]` | start the namespace's service too, and fail if it can't start |
| `After=pyite-apparmor.service` | `[Unit]` | start only after it, so the namespace exists first |
| `EnvironmentFile=/run/pyite-apparmor.env` | `[Service]` | read `AA_NS` into the service's environment |
| `ExecStart=/usr/bin/aa-exec -n ${AA_NS} -p sales-report -- /usr/local/bin/sales-report` | `[Service]` | `aa-exec` asks the kernel to switch to the profile at the next program start, then starts the job |

The first two lines matter as much as the last. Without the namespace there is nothing to confine the job with, and the worst outcome would be a job that quietly runs unconfined while everyone believes it is protected. A job that fails to start is noticed the next morning.

On a real server you wouldn't need the last line, because the profile attaches by path. systemd also has a setting of its own that names the profile for a service, and it follows the same principle: if the profile isn't loaded, the unit fails, unless you explicitly tell systemd to ignore the error ([systemd.exec(5)](https://manpages.debian.org/trixie/systemd/systemd.exec.5.en.html)).

**Task 4.** Make `sales-report.service` run the job in profile `sales-report`, then start it:

```bash on:srv1
systemctl edit --full sales-report.service
systemctl cat sales-report.service
systemctl start sales-report.service
journalctl -u sales-report.service -n 3 --no-pager
```

In the editor, add `Requires=pyite-apparmor.service` and `After=pyite-apparmor.service` under `[Unit]`, and `EnvironmentFile=/run/pyite-apparmor.env` above `ExecStart=`. Then make `ExecStart=` the `aa-exec` line from "How". `systemctl edit --full` reloads systemd when you save.

The other commands: `systemctl cat` prints the unit as systemd now has it; `systemctl start` runs the service once; `journalctl -u UNIT -n 3 --no-pager` prints the unit's last 3 log lines without a pager.

**Predict.** The team wants a log line per run. What will the confined service do when you set `LOG=` in `/etc/sales-report.conf`?

```show
title: "systemd starts the job inside the profile"
text: "Step through one run of the confined service, after the team turns the log on."
simplifies: "systemd's own steps (cgroup, journal) are left out; aa-exec asks for the change and the kernel makes it when the job starts."
stage:
  nodes:
    systemd: {at: [40, 140], icon: "⚙", label: "systemd"}
    aaexec: {at: [220, 140], icon: "⌨", label: "aa-exec"}
    job: {at: [400, 140], icon: "📄", label: "sales-report (confined)"}
    date: {at: [590, 50], icon: "⌨", label: "/usr/bin/date"}
    logf: {at: [590, 230], icon: "📜", label: "sales-report.log"}
  links:
    - systemd-aaexec
    - aaexec-job
    - job-date
    - job-logf
tables:
  "this run":
    columns: [access, rule, result]
    rows: []
simulate:
  - caption: "systemd reads AA_NS from /run/pyite-apparmor.env and starts aa-exec with the namespace and the profile."
    send: [{from: systemd, to: aaexec, label: "-n $AA_NS -p sales-report", color: "#1c7ed6"}]
  - caption: "aa-exec asks to change to sales-report at the next exec, then starts the job, which runs confined."
    send: [{from: aaexec, to: job, label: "exec", color: "#2b8a3e"}]
    tables: {"this run": {set: [["read data, write report", "in the profile", "allowed"]]}}
  - caption: "With LOG set, the job starts date: no exec rule, so DENIED. Then it creates the log file: no rule, DENIED (mknod, mask c). The script fails and so does the service."
    send: [{from: job, to: date, label: "exec", color: "#e8590c"}, {from: job, to: logf, label: "create", color: "#e8590c", at: 0.5}]
    tables: {"this run": {set: [["read data, write report", "in the profile", "allowed"], ["exec /usr/bin/date", "none", "DENIED"], ["create the log", "none", "DENIED"]]}}
    ports: {job:date: {text: "DENIED", tone: bad}, job:logf: {text: "DENIED", tone: bad}}
  - caption: "Add /usr/bin/date ix and /var/log/sales-report.log w, reload, and the next run passes, still in enforce mode. The profile grew by exactly two rules."
    tables: {"this run": {set: [["read data, write report", "in the profile", "allowed"], ["exec /usr/bin/date", "ix", "allowed"], ["create the log", "w", "allowed"]]}}
    ports: {job:date: {text: "ix", tone: ok}, job:logf: {text: "w", tone: ok}}
```

**Task 5.** Set `LOG=/var/log/sales-report.log` in `/etc/sales-report.conf`, start the service, read why it fails, and add exactly the rules it needs. The profile stays in enforce mode:

```bash on:srv1
sed -i 's|^LOG=.*|LOG=/var/log/sales-report.log|' /etc/sales-report.conf
systemctl start sales-report.service
journalctl -u sales-report.service -n 6 --no-pager
aalog | grep DENIED
nano /etc/apparmor.d/usr.local.bin.sales-report
apparmor_parser -r /etc/apparmor.d/usr.local.bin.sales-report
systemctl start sales-report.service
cat /var/log/sales-report.log
```

The `sed -i` line edits the settings file in place: it replaces the line that starts with `LOG=` by `LOG=/var/log/sales-report.log`. The rest you know: start, read the journal and the refusals, edit, reload, start again, and read the new log.

### What happened

After Task 4, the journal named `aa-exec` as the process that printed `sales-report: 2 shops summed`. So the job ran under the profile.

With the log turned on, it failed. The journal lines (without their dates), then `aalog`:

```text
aa-exec[606]: /usr/local/bin/sales-report: 14: date: Permission denied
aa-exec[601]: /usr/local/bin/sales-report: 14: cannot create /var/log/sales-report.log: Permission denied
systemd[1]: sales-report.service: Main process exited, code=exited, status=2/INVALIDARGUMENT
DENIED exec sales-report /usr/bin/date x
DENIED mknod sales-report /var/log/sales-report.log c
```

- `aa-exec[606]` and `aa-exec[601]`: the journal labels the service's output with the name of the program `ExecStart=` runs, `aa-exec`, and a process ID (systemd.exec(5), `SyslogIdentifier=`).
- `14:` is the line of the script that writes the log; it both runs `date` and creates the file.
- `status=2/INVALIDARGUMENT` is the script's exit status, 2, with the name systemd gives that number (systemd.exec(5), "Process exit codes").
- The two `DENIED` lines are the kernel's record of what the profile refused: running `/usr/bin/date`, and creating the log file.

**Two rules fix it:** `/usr/bin/date ix,` and `/var/log/sales-report.log w,`.

**Why `w` and not `a`, append, for a log?** Measured on `srv1`: with `a`, the run is still refused, `requested_mask="c"` (create), even when the file already exists. The shell's `>>` opens the file with "create if missing". apparmor.d(5) describes `a` as allowing only opens that ask for append; `w` covers creating the file too.

The profile still lists one log file, not `/var/log/**`: the job's new need, and no more.

The wider permission has a price. A program that may write its log may also overwrite it, so a job that has been taken over could erase its own traces. Append exists for that case: it refuses any open that doesn't promise to add at the end only ([apparmor.d(5)](https://manpages.debian.org/trixie/apparmor/apparmor.d.5.en.html)). Here the script's way of opening the file rules it out. Where a log is evidence, the lesson's own suggestion is to send its lines to a log service, so that the job never holds the file at all.

```quiz
question: "After a change, a confined service fails and the kernel log shows apparmor=DENIED for a file it now needs. What is the right fix?"
choices:
  - text: "Add a rule for that file with the least permission that works, reload, and keep enforce mode"
    correct: true
    why: "The profile should grow by exactly the new need; enforce mode stays on."
  - text: "Switch the profile to complain mode so the service works"
    why: "Complain mode protects nothing; it is for building a profile, not for running one."
  - text: "Remove aa-exec from ExecStart"
    why: "That runs the job unconfined again, with all of root's reach."
```

## Summary

- An AppArmor profile lists what one program may do, and anything it doesn't list is refused, even for root.
- A profile only takes access away: the ordinary permissions are checked first, and the profile second.
- The policy in force lives in the kernel. Editing a profile's file changes nothing until you load it.
- You built a profile in complain mode, from what the job really did, and stopped when a run logged nothing.
- Complain mode records what a run did, not what it should do, so a person decides about each line.
- You proved the difference in enforce mode: the same command, as the same root, read the password file unconfined and was refused inside the profile.
- The program sees an ordinary Permission denied; only the kernel log says that AppArmor refused.
- You confined the nightly service. When its needs grew, you added two rules and kept enforce mode on.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Profile | AppArmor's list of rules for one program | A profile: a list of what one program may do |
| File rule | A path, its permissions and a comma | A profile: a list of what one program may do |
| Inherit (ix) | Run another program and keep it inside the same profile | A profile: a list of what one program may do |
| Enforce mode | Refuses what the profile doesn't list, and logs it | Two modes |
| Complain mode | Logs what the profile doesn't list, and refuses nothing | Two modes |
| Attach by path | The kernel puts a program under the profile that names its path when it starts | Where AppArmor lives, and why this lab is different |
| Policy namespace | A separate box of profiles in one kernel | Where AppArmor lives, and why this lab is different |
| Unconfined | Running without a profile, with the ordinary permissions alone | Part 1 |
| Rate limit | The kernel prints only so many log messages at a time and drops the rest | Part 2 |

## Verify

```console
labctl check hardening-mac
```

The **Checks** panel runs the same checks. They read the profile's mode from `/sys/kernel/security/apparmor/policy/namespaces/$AA_NS/profiles/`, the unit's `ExecStart`, the job's output and log, and try `/etc/shadow` under the profile.

## Security lens

- A profile turns "root can do anything" into "this job can do these nine things". A hole in the job, or a command injected into it, is held to the list.
- Complain mode records what a run did, not what it should do. Read every `ALLOWED` line before it becomes a rule, and never leave a production profile in complain mode.
- Keep rules narrow: one file, not `/var/log/**`; `ix` for named programs, not `/usr/bin/* ix`. Each wildcard is a door.
- When root gets `Permission denied`, look in the kernel log for `apparmor="DENIED"` before touching permissions. The fix is a rule, never disabling AppArmor.
- Notice it: `DENIED` lines for a profile that worked yesterday mean the program changed, or something is trying what it shouldn't.

Why is a person still in the loop, when a tool could turn every logged access into a rule? SubDomain's authors kept that step manual on purpose. You confine a program because you don't trust it, so the fact that it tried to open a file is no proof that it should ([Cowan et al., 2000](https://www.usenix.org/legacy/publications/library/proceedings/lisa2000/full_papers/cowan/cowan.pdf)).

## Further consideration

1. The profile lets the job write `/srv/reports/daily.txt` as root. What could still go wrong if someone changed `REPORT=` in `/etc/sales-report.conf`, and what would you change: the profile, the file's owner, or the user the service runs as?
2. Complain mode only saw the code paths your runs took. How would you make sure a nightly job's rare paths, such as an error branch, are covered before you enforce?
3. AppArmor names files by path, and SELinux by the label on the file. If the job's reports moved to a new folder tomorrow, what would each of them need before the job worked again, and which is easier to get wrong?

## Reference

- [apparmor(7)](https://manpages.debian.org/trixie/apparmor/apparmor.7.en.html): enforce and complain modes, the DENIED and ALLOWED log formats, logging to the kernel log without auditd, audit rate limiting (Concepts, Parts 2–3)
- [apparmor.d(5)](https://manpages.debian.org/trixie/apparmor/apparmor.d.5.en.html): profile syntax, `r`, `w`, `a`, `m`, `ix`, `flags=(complain)`, globbing, shell scripts needing read access (Concepts, Parts 2, 4)
- [aa-status(8)](https://manpages.debian.org/trixie/apparmor/aa-status.8.en.html): listing loaded policy and `--filter.profiles` (Parts 1, 3)
- [aa-complain(8)](https://manpages.debian.org/trixie/apparmor-utils/aa-complain.8.en.html) and [aa-enforce(8)](https://manpages.debian.org/trixie/apparmor-utils/aa-enforce.8.en.html): switching a profile's mode (Parts 2–3)
- [apparmor_parser(8)](https://manpages.debian.org/trixie/apparmor/apparmor_parser.8.en.html): `-r`, `-R`, loading into a namespace, `/etc/apparmor/parser.conf` (Concepts, Part 2)
- [aa-exec(1)](https://manpages.debian.org/trixie/apparmor/aa-exec.1.en.html): starting a program in a profile and namespace, `-n`, `-p` (Parts 2–4)
- [aa-logprof(8)](https://manpages.debian.org/trixie/apparmor-utils/aa-logprof.8.en.html): turning log lines into rules, `-f` for a log file (Part 2)
- [Linux kernel: AppArmor](https://docs.kernel.org/admin-guide/LSM/apparmor.html): AppArmor as a Linux security module in the kernel, securityfs (Concepts, Part 1)
- [Linux kernel: /proc/sys/kernel, printk_ratelimit](https://docs.kernel.org/admin-guide/sysctl/kernel.html#printk-ratelimit): the kernel's message rate limit (Part 2)
- [Debian wiki: AppArmor](https://wiki.debian.org/AppArmor/HowToUse): AppArmor enabled by default on Debian, profiles in `/etc/apparmor.d` loaded at boot (Concepts)
- [systemd.exec(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html#EnvironmentFile=) and [systemd.service(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.service.html#Command%20lines): `EnvironmentFile=`, `${VAR}` in `ExecStart=`, `SyslogIdentifier=`, process exit codes (Part 4)
- [systemd.unit(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html): `Requires=` and `After=` (Part 4)
- [Docker: AppArmor security profiles for Docker](https://docs.docker.com/engine/security/apparmor/): the `docker-default` profile (Part 1)
- [shadow(5)](https://manpages.debian.org/trixie/passwd/shadow.5.en.html): what `/etc/shadow` holds (Part 3)
- Crispin Cowan, Steve Beattie, Greg Kroah-Hartman, Calton Pu, Perry Wagle and Virgil Gligor, ["SubDomain: Parsimonious Server Security"](https://www.usenix.org/legacy/publications/library/proceedings/lisa2000/full_papers/cowan/cowan.pdf), USENIX LISA 2000: least privilege for programs, the comparison with a user account per program, inherited limits, the error and the log entry, building a list from the log by hand (Introduction, Concepts, Parts 2 and 3, Security lens)
- [History of AppArmor](https://apparmor.net/about/history/), the AppArmor project: WireX, Immunix, Novell, Canonical, and the merge into Linux 2.6.36 (Introduction)
- [Linux 2.6.36](https://kernelnewbies.org/Linux_2_6_36), Kernel Newbies: the release date, 20 October 2010 (Introduction)
- Jonathan Corbet, ["The AppArmor debate begins"](https://lwn.net/Articles/181508/), LWN, 26 April 2006, and ["Kernel Summit 2006: Security"](https://lwn.net/Articles/191737/), LWN: paths against labels, and the answers (Part 3)
- [systemd.exec(5), Debian 13](https://manpages.debian.org/trixie/systemd/systemd.exec.5.en.html): the setting that names a service's AppArmor profile, and failing when it isn't loaded (Part 4)
