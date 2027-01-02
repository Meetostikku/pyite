# SELinux in a real AlmaLinux server

## Introduction

**What this lab is about.** Security-Enhanced Linux (SELinux) puts a label on every process and every file, and one system-wide policy decides which labels may touch which, even for root. The reading `hardening-reading-selinux` tells where it came from, from the 2000 prototype to Fedora's first policies, and explains the labels, modes and denials. It couldn't run them: the lab containers share the PYITE virtual machine's kernel, which runs AppArmor instead. This lab puts SELinux on a real server, enforcing, as AlmaLinux ships it, and follows one refusal from its symptom to its cause.

**Where this lab fits.** It comes after `hardening-mac`, the AppArmor lab, and the reading, in the module that `hardening-primer` opens. "Why this lab needs a whole VM" under Concepts explains how `srv1` gets a kernel of its own.

## Before you start

- `hardening-mac`: mandatory access control (MAC) against the permission bits, and AppArmor's profiles.
- `hardening-reading-selinux`: contexts, the three modes, `restorecon`, booleans and how to read a denial. This lab puts that reading to work on a live system.
- `users-permissions-modes` (module 26): owners, groups, permission bits, and why root skips them.
- **systemd services**: a service runs in the background, systemctl restarts it, and journalctl shows its log lines.

## Scenario

`srv1` is an AlmaLinux 9.9 server. A small application, `orders-app`, writes one line to the system log for every order it takes. The team wanted those lines in a file of their own, `/var/log/app/app.log`, so an administrator set it up:

1. They made a folder while working in root's home, `/root/app-logs`, and then moved it into place as `/var/log/app`.
2. They told the log service, `rsyslog`, to write everything from the application's log channel there.

The service restarted without an error, and `orders-app` runs without an error. But `/var/log/app` stays empty. The log service runs as root, and root may write anywhere the permission bits are concerned. So something else is saying no.

In this lab you look at SELinux on a real server, read the labels it decides by, find the refusal it logged, and fix the cause without switching SELinux off.

| Node | Platform | Role |
|---|---|---|
| `srv1` | AlmaLinux 9.9, a virtual machine with its own kernel (node kind `vm`) | the server with the application and its log |

`srv1` has no lab network: it is one server on its own.

Open a terminal on `srv1` from the topology with **CLI** (the command-line interface button): you are the user `learner` on the server, with `sudo` for root. The commands below start with `sudo` where they need root.

**What's real here.** Everything. `srv1` is not a container. It is a whole virtual machine (VM) that PYITE boots inside the lab node: its own Linux kernel (AlmaLinux's), its own boot through systemd, and SELinux enforcing as AlmaLinux ships it. The labels, the policy, the denials in the audit log and the tools are the real thing. The animated cards are drawings, not captures.

## Concepts for this lab

### Why this lab needs a whole VM

Every other lab node in PYITE is a container. A container is a group of processes with its own view of files and network, but it **shares the kernel** of the machine it runs on, here the PYITE VM. The kernel is where a Linux Security Module (LSM) such as SELinux or AppArmor makes its decisions, and the PYITE VM's Ubuntu kernel runs AppArmor, not SELinux. The reading `hardening-reading-selinux` measured that: `selinux` is missing from `/sys/kernel/security/lsm` there.

So `srv1` is built differently. The lab node runs QEMU (Quick Emulator), a machine emulator, which boots a complete AlmaLinux server from a disk image:

```mermaid
flowchart TB
  Mac["your computer"] --> VM["the PYITE VM (Ubuntu kernel, AppArmor)"]
  VM --> Node["lab node srv1: a container running QEMU"]
  Node --> Guest["the guest: AlmaLinux 9.9, its own kernel, SELinux enforcing"]
```

- The **guest** is the virtual machine QEMU runs. It has its own kernel, so it can run SELinux.
- When the PYITE VM offers **KVM** (Kernel-based Virtual Machine, Linux's hardware virtualization, which needs *nested virtualization* on a Mac with an Apple M3 or later), the guest's code runs directly on the processor and boots in about 25 seconds. Without it, QEMU translates every instruction in software (**TCG**, its Tiny Code Generator), which works the same but boots in one to two minutes.
- The guest has no network beyond its node: QEMU's user network with `restrict=on` gives it no way out (QEMU's documentation, "Network emulation"). Your **CLI** reaches it over SSH (Secure Shell) from inside the node.

### Labels, and who decides

SELinux puts a **security context**, a label, on every process and every file, and decides each access by comparing the two labels against its **policy**. A context has four fields, `user:role:type:level`, as the reading showed. In the policy AlmaLinux uses (*targeted*), the **type** does nearly all the work:

- A process's type is called its **domain**: for example `syslogd_t` for the log service.
- A file's type says what kind of thing it is: `var_log_t` for log files, `admin_home_t` for root's home folder.
- The policy is a long list (thousands) of **allow rules**, such as "`syslogd_t` may create and write files in folders of type `var_log_t`". Anything not allowed is refused. This is *type enforcement* (selinux(8); Red Hat, *Using SELinux* for Red Hat Enterprise Linux (RHEL) 9, "Getting started with SELinux").

This check comes **after** the permission bits. A process must pass both. Root passes the permission bits, but not SELinux's rules, so on an SELinux system root is held to the policy too.

Holding root to a policy was the point of the design. Peter Loscocco and Stephen Smalley, who presented SELinux in 2001, wrote that many services have to run with far more rights than their job needs, so that a flaw in any one of them can give away the whole system ([Loscocco and Smalley, 2001, section 1](https://www.usenix.org/legacy/publications/library/proceedings/usenix01/freenix01/full_papers/loscocco/loscocco.pdf)). A log service is a good example. It runs as root here, but it has no business in root's home folder.

The order of the two checks helps when you troubleshoot. If the permission bits already refuse, the kernel normally doesn't ask the security module at all ([Wright et al., 2002, section 3](https://www.usenix.org/legacy/event/sec02/full_papers/wright/wright.pdf)). So a refusal by the permission bits leaves no SELinux record, and an SELinux record tells you that the permission bits had already said yes.

### Where a file's label comes from

- A **new** file usually takes the type of the folder it is made in (the policy can name another one for some paths).
- `mv` within one file system **keeps** the label: it renames the file, it does not create it again. `cp` makes a new file, which gets the label of its new place (Red Hat, *Using SELinux*, "SELinux contexts for files" and the `cp` and `mv` notes there).
- The policy also holds a list of **file contexts**: the label each path *should* have, such as `/var/log(/.*)?` → `var_log_t`. `restorecon` sets a file's label back to what that list says (restorecon(8)), and `matchpathcon` prints what it says (matchpathcon(8)).

Why does a label stay with the file instead of following the path? The designers tied it to the file's inode, its record on the disk, so that renaming things doesn't change what they are ([Loscocco and Smalley, 2001, section 3.2](https://www.usenix.org/legacy/publications/library/proceedings/usenix01/freenix01/full_papers/loscocco/loscocco.pdf)). For protection that is what you want: a secret file moved to a public folder is still labeled as secret. The cost is the administrator's surprise when a file is moved in order to *become* something else.

The list of file contexts is what connects paths and labels again. Each entry is a pattern that has to match the whole path ([selabel_file(5)](https://github.com/SELinuxProject/selinux/blob/main/libselinux/man/man5/selabel_file.5)). That explains the odd ending of the example above: the part in parentheses means "and, optionally, a slash and anything after it", so the entry covers the folder itself and everything in it. The list is for the tools that set labels. The kernel doesn't look at it when it decides on an access: by then, only the label counts.

### Where refusals go

When SELinux refuses an access, the kernel writes an **AVC** record (Access Vector Cache, the part of SELinux that remembers decisions made by its security server, so they are not worked out again each time) to the audit log, `/var/log/audit/audit.log`, kept by the audit daemon, `auditd`. `ausearch` searches that log (ausearch(8)):

- `-m AVC` keeps only AVC records.
- `-x rsyslogd` keeps those of one program, by its executable's name.
- `-i` turns numbers into names (user IDs, system call names, and the hex-encoded command name).
- In a script, add `--input-logs`: when its input is a pipe, `ausearch` reads that instead of the log files (ausearch(8)).

The log matters more here than with ordinary permissions, because the program can't tell you much. SELinux returns the same error codes that Linux programs already knew, so that existing applications can run unchanged ([Loscocco and Smalley, 2001, section 4](https://www.usenix.org/legacy/publications/library/proceedings/usenix01/freenix01/full_papers/loscocco/loscocco.pdf)). A program that reports "Permission denied" is passing on all it was told. The labels, and which check said no, are only in the audit log.

## Part 1 — A real server, enforcing

### The idea

Before trusting what SELinux tells you, check what you are on: a real kernel with SELinux, and which mode it is in.

### See it

The kernel's list of active security modules, and its version:

```bash on:srv1
cat /sys/kernel/security/lsm; echo
uname -r
```

```text
lockdown,capability,landlock,yama,selinux,bpf
5.14.0-741.27.1.el9_9.aarch64
```

- `selinux` is in the list here, where the PYITE VM's list had `apparmor`.
- `5.14.0-…el9_9` is AlmaLinux 9.9's own kernel (`el9` for Enterprise Linux 9), not the PYITE VM's Ubuntu kernel. On an x86 computer the last part is `x86_64`.

Now SELinux's mode:

```bash on:srv1
getenforce
sestatus
```

```text
Enforcing
SELinux status:                 enabled
SELinuxfs mount:                /sys/fs/selinux
SELinux root directory:         /etc/selinux
Loaded policy name:             targeted
Current mode:                   enforcing
Mode from config file:          enforcing
Policy MLS status:              enabled
Policy deny_unknown status:     allowed
Memory protection checking:     actual (secure)
Max kernel policy version:      33
```

Line by line, the ones that matter here:

| Line | Meaning |
|---|---|
| `Enforcing` (from `getenforce`) | SELinux refuses what the policy doesn't allow, and logs it |
| `Loaded policy name: targeted` | the policy AlmaLinux ships: it confines chosen services, and leaves users' own programs mostly unconfined |
| `Current mode: enforcing` | the mode now, in the running kernel; `setenforce` changes it until the next boot |
| `Mode from config file: enforcing` | the mode `/etc/selinux/config` sets, which the next boot starts in |

From the node's own shell (the **Shell** button, not CLI) you can also see how the guest is running: `pyite-vm status` prints `accelerator: kvm` or `accelerator: tcg`. The node's **Guest** view shows the same.

```show
title: "Where srv1 runs"
text: "Step through the layers between your computer and srv1's kernel, and where SELinux makes its decisions."
simplifies: "One lab node is drawn; the PYITE VM runs many. The guest's disk, its boot firmware and the SSH forward are left out."
stage:
  nodes:
    mac: {at: [80, 140], icon: "💻", label: "your computer"}
    vm: {at: [300, 140], kind: server, label: "PYITE VM (AppArmor)"}
    node: {at: [520, 140], kind: host, label: "srv1 node: QEMU"}
    guest: {at: [740, 140], kind: server, label: "AlmaLinux (SELinux)"}
  links:
    - mac-vm
    - vm-node
    - node-guest
tables:
  "kernels":
    columns: [where, kernel, "security module"]
    rows:
      - ["PYITE VM", "Ubuntu 6.8", "AppArmor"]
simulate:
  - caption: "Your computer runs the PYITE VM. Every ordinary lab node is a container on that VM's one Ubuntu kernel, which runs AppArmor."
    send: [{from: mac, to: vm, label: "start lab", color: "#1c7ed6"}]
  - caption: "srv1's node is a container too, but all it runs is QEMU, the machine emulator."
    send: [{from: vm, to: node, label: "start QEMU", color: "#1c7ed6"}]
  - caption: "QEMU boots a whole AlmaLinux server: firmware, GRUB, its own kernel, systemd. With KVM it runs at nearly full speed; without it, in software."
    send: [{from: node, to: guest, label: "boot", color: "#2b8a3e"}]
    tables: {"kernels": {set: [["guest srv1", "AlmaLinux 5.14 (el9)", "SELinux, enforcing"]]}}
    ports: {guest:node: {text: "own kernel", tone: ok}}
  - caption: "Your CLI is an SSH session from the node into the guest. Every command you type runs under the guest's kernel, so SELinux decides on it."
    send: [{from: node, to: guest, label: "SSH (CLI)", color: "#868e96"}]
```

**Predict.** Your shell runs as `learner` through `sudo`. Will `getenforce` print something different for root?

**Task 1.** Write SELinux's current mode into `~/answers/mode`:

```bash on:srv1
getenforce > ~/answers/mode
cat ~/answers/mode
```

- `getenforce` prints one word: `Enforcing`, `Permissive` or `Disabled` (getenforce(8)).
- `> ~/answers/mode` writes it into the answer file in your home folder.

### What happened

`getenforce` prints the same for every user: the mode is a setting of the running kernel, not of a user. You read it from the kernel's own file system for SELinux, `/sys/fs/selinux` (the `SELinuxfs mount` line), where `cat /sys/fs/selinux/enforce` prints `1` for enforcing.

Two settings, two lifetimes: `setenforce 0` would switch the running kernel to permissive (refusals only logged) until the next boot, and the `SELINUX=` line in `/etc/selinux/config` decides the mode at boot. This lab never switches SELinux off: in permissive mode the server would log the problem in Part 3 and do nothing about it.

Having two settings is a safety net in both directions. A temporary change can't outlive a reboot by accident, and a mistake in the file doesn't touch the running server until you restart it. The catch is that they can disagree without anyone noticing, sometimes for months. That is why the status output shows both, one under the other, and why it is worth reading both lines on a server you didn't set up.

```quiz
question: "sestatus says Current mode: enforcing and Mode from config file: permissive. What happens at the next boot?"
choices:
  - text: "The server starts in permissive mode: the config file decides the mode at boot"
    correct: true
    why: "Current mode is the running kernel's; /etc/selinux/config is read at boot."
  - text: "It stays enforcing: the current mode is saved at shutdown"
    why: "setenforce changes the running kernel only; nothing writes it back to the file."
  - text: "SELinux is switched off"
    why: "Permissive still runs SELinux and logs every refusal; only SELINUX=disabled (or a kernel option) turns it off."
```

## Part 2 — Labels on processes and files

### The idea

SELinux decides by labels, so the first thing to do with any SELinux question is to read the two labels involved: the process's and the file's.

### See it

Most tools take `-Z` to show labels. The log service's process:

```bash on:srv1
ps -eZ | grep rsyslogd
```

```text
system_u:system_r:syslogd_t:s0     1131 ?        00:00:00 rsyslogd
```

Read the label field by field: user `system_u`, role `system_r`, type `syslogd_t`, level `s0`. Your process number will differ. The type, `syslogd_t`, is rsyslog's **domain**: the policy's rules for the log service are all written for `syslogd_t`.

Your own shell, for comparison:

```bash on:srv1
id -Z
```

```text
unconfined_u:unconfined_r:unconfined_t:s0-s0:c0.c1023
```

`unconfined_t` is the domain the targeted policy gives users who log in: it is allowed almost everything. The targeted policy confines services, which face the network and run all the time, and leaves you mostly free (Red Hat, *Using SELinux*, "Getting started with SELinux").

It wasn't always so. An earlier, stricter policy made many applications fail unexpectedly, and confining only critical ones let SELinux be on by default ([Morris, 2008, section 1.2](https://www.kernel.org/doc/ols/2008/ols2008v2-pages-101-114.pdf)). You are seeing the result of that decision: a tight domain for the log service, and a loose one for you. It also means that a test in your own shell proves little about a service. Your shell may write to a folder that the service is refused.

Now files. The system's log folder and the application's:

```bash on:srv1
ls -dZ /var/log /var/log/app
sudo ls -Z /var/log/messages
```

```text
       system_u:object_r:var_log_t:s0 /var/log
unconfined_u:object_r:admin_home_t:s0 /var/log/app
system_u:object_r:var_log_t:s0 /var/log/messages
```

- `/var/log` and the system's main log file, `/var/log/messages`, are type `var_log_t`.
- `/var/log/app` is type `admin_home_t`: the type of root's home folder, `/root`. It is in the wrong place for its label.
- `-d` lists the folder itself, not what is in it.

```show
title: "Two labels, one rule"
text: "Step through how SELinux decides when rsyslogd opens a file in a folder."
simplifies: "One allow rule is drawn; the targeted policy has thousands. The permission-bit check, which root passes, happens first and is not shown."
stage:
  nodes:
    proc: {at: [80, 140], icon: "⚙", label: "rsyslogd: syslogd_t"}
    policy: {at: [400, 40], icon: "📜", label: "the policy"}
    logdir: {at: [720, 80], icon: "📁", label: "/var/log"}
    appdir: {at: [720, 220], icon: "📁", label: "/var/log/app"}
  links:
    - proc-policy
    - proc-logdir
    - proc-appdir
start:
  ports: {logdir:proc: {text: "var_log_t", tone: info}, appdir:proc: {text: "admin_home_t", tone: warn}}
tables:
  "rules for syslogd_t (simplified)":
    columns: [target type, may]
    rows:
      - ["var_log_t", "create and write files"]
      - ["admin_home_t", "(no rule)"]
simulate:
  - caption: "rsyslogd, in domain syslogd_t, wants to create messages in /var/log. SELinux looks up syslogd_t → var_log_t in the policy."
    send: [{from: proc, to: policy, label: "syslogd_t → var_log_t?", color: "#1c7ed6"}]
  - caption: "There is an allow rule, so the write goes ahead."
    send: [{from: proc, to: logdir, label: "write", color: "#2b8a3e"}]
    ports: {logdir:proc: {text: "allowed", tone: ok}}
  - caption: "Now rsyslogd wants to create app.log in /var/log/app, labeled admin_home_t. No rule lets syslogd_t write there."
    send: [{from: proc, to: policy, label: "syslogd_t → admin_home_t?", color: "#1c7ed6"}]
  - caption: "So SELinux refuses, root or not, and the kernel logs an AVC record. Part 3 finds it."
    send: [{from: proc, to: appdir, label: "write", color: "#c92a2a", drop: "denied"}]
    ports: {appdir:proc: {text: "denied", tone: bad}}
```

**Predict.** rsyslogd runs as root. Will changing `/var/log/app`'s owner or permission bits (`chmod 777`) make it write the file?

**Task 2.** Write the type rsyslogd runs in (its domain) into `~/answers/rsyslog-type`:

```bash on:srv1
ps -C rsyslogd -o label= | cut -d: -f3 > ~/answers/rsyslog-type
cat ~/answers/rsyslog-type
```

- `ps -C rsyslogd -o label=` prints only the label of the processes named `rsyslogd`, without a heading (`label=` with nothing after `=`).
- `cut -d: -f3` keeps the third field when the line is split at each `:`, which is the type.

### What happened

You read both labels in the problem: a process in `syslogd_t`, and a folder of type `admin_home_t`. Nothing about owners or permission bits came into it. That is the answer to the prediction: `chmod 777` would change the permission bits, which root passes already, and leave the type, which is what SELinux is refusing on.

The folder got `admin_home_t` from where it was made. A new folder takes its parent's type, and `/root` is `admin_home_t`; then `mv` kept that label when it moved the folder to `/var/log`.

Nobody made an obvious mistake here, and that is what makes this fault common. Every step worked, and the usual listing of the folder looks normal. The wrong part shows only when you ask for the label, so make that a habit whenever a service can't use a file that looks fine.

```quiz
question: "An administrator copies (cp) a file from /root into /var/log instead of moving it. Which type does the copy get?"
choices:
  - text: "var_log_t: cp makes a new file, which takes the label of its new place"
    correct: true
    why: "Only mv keeps the old label; a new file is labeled where it is created."
  - text: "admin_home_t: a file keeps its label wherever it goes"
    why: "That is what mv does, because it renames instead of creating."
  - text: "unconfined_t: the label of the user who ran cp"
    why: "unconfined_t is a process domain; files get object types such as var_log_t."
```

## Part 3 — Finding the refusal

### The idea

The service printed no error about it, so the evidence is in the audit log. Every SELinux refusal is recorded there with both labels, the program, and what it wanted to do.

### See it

The application's first order, `1001`, was logged when `srv1` started. Look for the AVC records rsyslogd left then:

```bash on:srv1
sudo ausearch -m AVC -x rsyslogd -i | tail -n 4
```

```text
----
type=PROCTITLE msg=audit(12/21/2026 07:45:06.650:142) : proctitle=/usr/sbin/rsyslogd -n
type=SYSCALL msg=audit(12/21/2026 07:45:06.650:142) : arch=aarch64 syscall=openat success=no exit=EACCES(Permission denied) a0=AT_FDCWD a1=0xffff74007fe0 a2=O_WRONLY|O_CREAT|O_NOCTTY|O_APPEND|O_CLOEXEC a3=0x1a4 items=0 ppid=1 pid=1131 auid=unset uid=root gid=root euid=root suid=root fsuid=root egid=root sgid=root fsgid=root tty=(none) ses=unset comm=rs:main Q:Reg exe=/usr/sbin/rsyslogd subj=system_u:system_r:syslogd_t:s0 key=(null)
type=AVC msg=audit(12/21/2026 07:45:06.650:142) : avc:  denied  { write } for  pid=1131 comm=rs:main Q:Reg name=app dev="vda3" ino=25266264 scontext=system_u:system_r:syslogd_t:s0 tcontext=unconfined_u:object_r:admin_home_t:s0 tclass=dir permissive=0
```

Your times and numbers will differ, and on an x86 computer `arch=` says `x86_64`. One event is a group of records with the same serial number (`:142`), between `----` lines. Read the AVC record field by field:

| Field | Here | Meaning |
|---|---|---|
| `denied { write }` | write | the permission that was refused |
| `comm=rs:main Q:Reg` | rsyslog's worker thread | the command name; rsyslog names its threads, so it isn't `rsyslogd` |
| `name=app` | the folder | the object's name (not its full path) |
| `scontext=…:syslogd_t:s0` | rsyslogd's label | the **source** context: who asked |
| `tcontext=…:admin_home_t:s0` | the folder's label | the **target** context: what it asked for |
| `tclass=dir` | a folder | the kind of object: `dir`, `file`, `tcp_socket`… |
| `permissive=0` | enforcing | the access was really refused (`1`: only logged) |

The record of type `SYSCALL` above it says what the program was doing: `openat` with `O_CREAT`, creating `app.log`, as `uid=root`, and it failed with `EACCES(Permission denied)`. To create a file in a folder you need write on the folder, which is what was refused.

Run `orders-app 1003` now and search again: no new record appears. After a failed open, rsyslog **suspends** that output and tries it again only after a while (`sudo journalctl -u rsyslog | tail -n 2` shows "suspended … next retry is …"), so new orders are not even attempted until then.

```show
title: "From a refused write to an AVC record"
text: "Step through what happens between rsyslogd's refused open and the line ausearch shows you."
simplifies: "The kernel's audit queue and auditd's own rules are left out; one event is drawn."
stage:
  nodes:
    proc: {at: [80, 140], icon: "⚙", label: "rsyslogd (root)"}
    kernel: {at: [330, 140], kind: server, label: "kernel: SELinux"}
    auditd: {at: [580, 140], icon: "📝", label: "auditd"}
    log: {at: [830, 140], icon: "📄", label: "audit.log"}
  links:
    - proc-kernel
    - kernel-auditd
    - auditd-log
tables:
  "the AVC record":
    columns: [field, value]
    rows:
      - ["denied", "{ write }"]
simulate:
  - caption: "rsyslogd calls openat to create app.log in /var/log/app. The permission bits pass: it is root."
    send: [{from: proc, to: kernel, label: "openat O_CREAT", color: "#1c7ed6"}]
  - caption: "SELinux finds no rule for syslogd_t writing a dir of type admin_home_t, so the call fails with EACCES (Permission denied)."
    send: [{from: kernel, to: proc, label: "EACCES", color: "#c92a2a"}]
    ports: {proc:kernel: {text: "denied", tone: bad}}
  - caption: "The kernel hands an AVC record, with a SYSCALL record for the same event, to the audit daemon."
    send: [{from: kernel, to: auditd, label: "AVC + SYSCALL", color: "#e8590c"}]
    tables: {"the AVC record": {set: [["scontext", "syslogd_t"], ["tcontext", "admin_home_t"], ["tclass", "dir"], ["permissive", "0"]]}}
  - caption: "auditd writes them to /var/log/audit/audit.log, where ausearch -m AVC finds them."
    send: [{from: auditd, to: log, label: "write", color: "#868e96"}]
```

**Predict.** `-x rsyslogd` matched, but `-c rsyslogd` (by command name) finds nothing. Why?

**Task 3.** Write the type of the object rsyslogd was refused (from `tcontext`) into `~/answers/denied-type`:

```bash on:srv1
sudo ausearch -m AVC -x rsyslogd | grep -o 'tcontext=[^ ]*' | tail -n 1
```

Then write just the type, the third field of that context, into the file, for example with `echo <type> > ~/answers/denied-type`.

- `grep -o 'tcontext=[^ ]*'` prints only the matching part of each line: `tcontext=` and everything up to the next space.
- `tail -n 1` keeps the latest.

### What happened

The audit record names both sides: `syslogd_t` wanted `{ write }` on a `dir` of type `admin_home_t`, and the policy has no rule for that. It was root, and the permission bits would have let it through: this is SELinux alone.

Why does one refusal produce several records? Each part of the kernel writes down what it knows. SELinux knows the two labels and the permission. The part that handles system calls knows which call it was, with which options, by which user, and how it ended. The shared serial number lets you put them together. Read the AVC record for *why* it was refused, and the system call record for *what the program was trying to do*.

The prediction: `-c` matches the `comm` field, which is the thread name `rs:main Q:Reg`, while `-x` matches the executable. In the raw log, `comm` is even written in hex (`comm=72733A6D…`), because it contains spaces; `-i` decodes it.

From here there are three kinds of fix, and only one is right for this problem. The second uses audit2allow, a tool that writes allow rules from logged denials:

| Fix | What it does | Here |
|---|---|---|
| `setenforce 0` | switches SELinux to permissive for the whole server | wrong: removes the protection from every service |
| a local policy module (`audit2allow -M`) | adds an allow rule `syslogd_t → admin_home_t` | wrong: lets the log service write into root's home type everywhere |
| `restorecon` | gives the folder the label the policy already names for `/var/log/app` | right: the label is the mistake, not the policy |

All three would make the error go away, so "it works now" can't tell you which was right. Ask instead what else each one changes. The first changes every service on the server. The second changes one service's rights over every object of that type. The third changes one folder. audit2allow's own manual page gives the same warning in its own way: its suggestions are sometimes broad, and it is often better to make a narrower change than to load them blindly ([audit2allow(1)](https://github.com/SELinuxProject/selinux/blob/main/python/audit2allow/audit2allow.1)).

```quiz
question: "An AVC record shows permissive=1. What did the process experience?"
choices:
  - text: "Nothing: the access was allowed and only logged, because SELinux (or that domain) is permissive"
    correct: true
    why: "permissive=1 marks a denial that was logged but not enforced."
  - text: "Permission denied, but it may retry"
    why: "That is permissive=0, an enforced denial."
  - text: "It was killed"
    why: "SELinux refuses system calls; it does not kill processes."
```

## Part 4 — Putting the label right

### The idea

The policy already knows what `/var/log/app` should be: everything under `/var/log` is a log folder. The folder carries the wrong label because of how it was made. Restoring the label fixes this folder and changes nothing else on the server.

### How

First ask the policy what the path should be, and compare it with what it is:

```bash on:srv1
matchpathcon /var/log/app
ls -dZ /var/log/app
```

```text
/var/log/app	system_u:object_r:var_log_t:s0
unconfined_u:object_r:admin_home_t:s0 /var/log/app
```

`matchpathcon` prints the context the policy's file-context list gives that path: `var_log_t`, like the rest of `/var/log`. The folder has `admin_home_t`. `sudo restorecon -n -v -R /var/log/app` shows the change without making it (`-n`: no change): `Would relabel /var/log/app from unconfined_u:object_r:admin_home_t:s0 to unconfined_u:object_r:var_log_t:s0`.

```show
title: "restorecon reads the list and fixes the label"
text: "Step through restorecon on /var/log/app, and the log line that follows."
simplifies: "Only the type is drawn; restorecon also resets user and role where its options say so. rsyslog's retry timer is left out: the lab restarts it."
stage:
  nodes:
    admin: {at: [80, 60], icon: "👤", label: "you: sudo restorecon"}
    fc: {at: [400, 60], icon: "📜", label: "file contexts"}
    appdir: {at: [720, 140], icon: "📁", label: "/var/log/app"}
    proc: {at: [80, 220], icon: "⚙", label: "rsyslogd: syslogd_t"}
  links:
    - admin-fc
    - admin-appdir
    - proc-appdir
start:
  ports: {appdir:admin: {text: "admin_home_t", tone: bad}}
simulate:
  - caption: "restorecon looks up /var/log/app in the policy's file-context list: /var/log(/.*)? is var_log_t."
    send: [{from: admin, to: fc, label: "/var/log/app?", color: "#1c7ed6"}]
  - caption: "It relabels the folder from admin_home_t to var_log_t, and with -R everything inside it."
    send: [{from: admin, to: appdir, label: "relabel", color: "#2b8a3e"}]
    ports: {appdir:admin: {text: "var_log_t", tone: ok}}
  - caption: "rsyslog gave up on its file after the refusal and only retries now and then, so restart it. Now syslogd_t → var_log_t is allowed, and app.log is created."
    send: [{from: proc, to: appdir, label: "create app.log", color: "#2b8a3e"}]
    ports: {appdir:proc: {text: "allowed", tone: ok}}
```

**Predict.** After `restorecon`, which type will the new file `app.log` get, and why?

**Task 4.** Restore the folder's label, restart rsyslog, and log an order:

```bash on:srv1
sudo restorecon -Rv /var/log/app
sudo systemctl restart rsyslog
orders-app 1004
sudo cat /var/log/app/app.log
sudo ls -lZ /var/log/app
```

```text
Relabeled /var/log/app from unconfined_u:object_r:admin_home_t:s0 to unconfined_u:object_r:var_log_t:s0
Dec 21 07:45:12 srv1 orders-app[1265]: order 1004 received
total 4
-rw-------. 1 root root system_u:object_r:var_log_t:s0 59 Dec 21 07:45 app.log
```

- `restorecon -R -v`: `-R` goes into the folder's contents too, and `-v` prints each label it changes (restorecon(8)).
- `systemctl restart rsyslog`: rsyslog suspended its output file after the refusal and retries it only every so often (its own log says "suspended … next retry is …"); a restart opens it at once.
- Your times and numbers will differ.

### What happened

`restorecon` put back the type the policy names for that path, so the rule `syslogd_t` → `var_log_t` applied, and the file was created. The new `app.log` got `var_log_t` from its folder: the answer to the prediction. SELinux stayed enforcing the whole time, and no rule was added to the policy.

`restorecon` kept the user field, `unconfined_u`, and changed only the type. That is its default: without `-F` it resets only the type, which is the part the policy decides by.

Look at the new log file once more: it holds order 1004 and none of the earlier ones. Fixing the label repaired the future, not the past. While an output is suspended, rsyslog waits before it tries again, and it makes the wait longer when several tries fail, so that a broken destination doesn't eat up the server's resources.

The documentation says that failed actions discard messages ([rsyslog documentation, "Actions"](https://docs.rsyslog.com/doc/configuration/actions.html)). That the missing orders were discarded this way is the lesson's own reading of the output, not something the page states about this case.

If it is right, on a server where those lines matter a refusal like this one is lost data, which is a good reason to look for denials right after setting up a new log and not weeks later.

`restorecon` works because the path is one the policy already knows. If the team had put their log in a new place, for example `/srv/orders/log`, the policy would give it a type such as `var_t`, and `restorecon` would put that back. Then you would first teach the policy the new path, `semanage fcontext -a -t var_log_t "/srv/orders/log(/.*)?"`, and run `restorecon` after it, as the reading showed. `semanage` is in the package `policycoreutils-python-utils`, which this server's image doesn't install.

```quiz
question: "Why is restorecon a better fix here than adding an allow rule with audit2allow?"
choices:
  - text: "The policy was right and the label was wrong; restorecon fixes only that folder and widens nothing"
    correct: true
    why: "A new rule syslogd_t → admin_home_t would let the log service write wherever that type is, root's home included."
  - text: "audit2allow doesn't work in enforcing mode"
    why: "It works from the audit log in any mode; the problem is what the rule would allow."
  - text: "restorecon also switches SELinux to permissive while it runs"
    why: "It changes labels only; the mode stays enforcing."
```

> **Think about it:** after a relabel or a restore from a backup, many files could have the wrong labels at once. What does `touch /.autorelabel` and a reboot do on a Red Hat family server, and why would you schedule it?

## Summary

- SELinux decides in the kernel, so it needs a server with its own SELinux kernel. You confirmed that srv1, a virtual machine, has one and is enforcing.
- The running mode and the mode at boot are two settings, and they can disagree.
- SELinux compares the process's type with the object's type. You read both: syslogd_t for the log service, and admin_home_t for the folder.
- A moved folder keeps its old label, so a folder made in root's home was still labeled as root's home under /var/log.
- Root passes the permission bits but is still held to the policy, so changing owners or modes would not have helped.
- The program only reports Permission denied. The audit record names both labels, the refused permission and the kind of object.
- The policy was right and the label was wrong. You restored the label, and the log service could write while SELinux stayed enforcing.
- A fix doesn't bring back the lines that were refused earlier, so look for denials right after setting up a new log.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Guest | A virtual machine with its own kernel, here run by QEMU | Why this lab needs a whole VM |
| Security context (label) | Four fields, user, role, type and level, on every process and file | Labels, and who decides |
| Domain | The type of a process | Labels, and who decides |
| Allow rule | A line of the policy that permits one domain an action on one type | Labels, and who decides |
| Targeted policy | The policy AlmaLinux ships: confines chosen services, leaves users mostly free | Part 1 |
| File contexts | The policy's list of the label each path should have | Where a file's label comes from |
| restorecon | The command that sets a file's label back to what that list says | Where a file's label comes from |
| AVC record | The audit log entry for an access SELinux refused | Where refusals go |
| Source context | The label of the process that asked | Part 3 |
| Target context | The label of the object it asked for | Part 3 |

## Verify

```console
labctl check hardening-selinux-guest
```

The **Checks** panel runs the same checks, in the guest as root. They read your answer files, the live labels, and the mode. Task 4's check sends one order of its own and looks for its line in `/var/log/app/app.log`, and it fails if SELinux is not enforcing.

## Security lens

- Keep SELinux enforcing. A denial is information: read the AVC record before changing anything.
- Prefer, in this order: put a wrong label right (`restorecon`); teach the policy a new path (`semanage fcontext`) or switch a boolean (a ready-made on/off switch) the policy already has; write a local policy module only when nothing else fits, and read every rule it adds.
- `mv` keeps labels. When you set up a folder for a service, make it in its final place, or run `restorecon` after moving it.

## Further consideration

- `sealert` (package `setroubleshoot-server`) explains denials in plain words and suggests fixes; it is not on this server. Read its suggestions with the same care as an `audit2allow` rule.
- A guest VM node costs far more than a container: about 1 gigabyte (GB) of memory, and on computers without KVM one to two minutes to boot. That is why PYITE uses one only where a container can't show the real thing.

## Reference

- selinux(8), getenforce(8), sestatus(8), restorecon(8), matchpathcon(8), ausearch(8), ps(1) `-Z`, ls(1) `-Z`: the manual pages on `srv1` (`man <name>`).
- Red Hat, *Using SELinux*, Red Hat Enterprise Linux 9: "Getting started with SELinux", "Changing SELinux states and modes", "Troubleshooting problems related to SELinux" (docs.redhat.com). AlmaLinux 9 is built from the same sources.
- The SELinux Project, *The SELinux Notebook*: "Type Enforcement", "Auditing SELinux Events" (github.com/SELinuxProject/selinux-notebook).
- QEMU documentation, "Network emulation": user networking and its `restrict` option (qemu.org/docs).
- rsyslog documentation, "omfile: File Output Module", and action suspension and retry (rsyslog.com/doc).
- PYITE's guest-VM lab nodes: the node kind `vm` (docs/INSTALL.md, "Guest VMs").
- Peter Loscocco and Stephen Smalley, ["Integrating Flexible Support for Security Policies into the Linux Operating System"](https://www.usenix.org/legacy/publications/library/proceedings/usenix01/freenix01/full_papers/loscocco/loscocco.pdf), USENIX FREENIX 2001: services with too many rights, labels tied to inodes, ordinary error codes (Concepts)
- Chris Wright, Crispin Cowan, James Morris, Stephen Smalley and Greg Kroah-Hartman, ["Linux Security Modules: General Security Support for the Linux Kernel"](https://www.usenix.org/legacy/event/sec02/full_papers/wright/wright.pdf), USENIX Security 2002: the module is asked after the kernel's own checks (Concepts)
- James Morris, ["Have You Driven an SELinux Lately?"](https://www.kernel.org/doc/ols/2008/ols2008v2-pages-101-114.pdf), Linux Symposium 2008: from Fedora Core 2's strict policy to the targeted one (Part 2)
- [selabel_file(5)](https://github.com/SELinuxProject/selinux/blob/main/libselinux/man/man5/selabel_file.5), the SELinux Project: file-context patterns match the whole path (Concepts)
- [audit2allow(1)](https://github.com/SELinuxProject/selinux/blob/main/python/audit2allow/audit2allow.1), the SELinux Project: its suggestions can be broad (Part 3)
- [Actions](https://docs.rsyslog.com/doc/configuration/actions.html), rsyslog documentation: the growing wait, and discarded messages (Part 4)
