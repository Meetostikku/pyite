# SELinux

## Introduction

**What SELinux is, and the problem it solves.** In lab `hardening-mac`, you confined a program with AppArmor. An AppArmor profile lists file paths a program may use, and the kernel blocks everything else. That works well for files, but paths have limits: a file's path changes when you move it, and network ports have no file path at all.

Red Hat Enterprise Linux (RHEL), CentOS Stream, and Fedora solve this with a different mandatory access control (MAC) system: **Security-Enhanced Linux (SELinux)**. Instead of naming paths, SELinux puts a **label** on every process, file, and network port. One system-wide policy then states which process labels may touch which file or port labels.

**Where it came from.** The United States National Security Agency (NSA), working with Secure Computing Corporation, had designed a flexible mandatory access control architecture called Flask. On 22 December 2000, Peter Loscocco announced a prototype Security-Enhanced Linux on the Linux kernel mailing list, released under the GNU General Public License.

The idea was tried on several research systems before Linux. The NSA and Secure Computing Corporation built two prototypes on the Mach kernel, and then moved the design to Fluke, a research operating system from the Flux group at the University of Utah ([Loscocco and Smalley, 2001, section 1](https://www.usenix.org/legacy/publications/library/proceedings/usenix01/freenix01/full_papers/loscocco/loscocco.pdf)). The 1999 paper that describes Flask carries names from all three places: Ray Spencer of Secure Computing Corporation, Stephen Smalley and Peter Loscocco, then both at the NSA, and Mike Hibler, David Andersen and Jay Lepreau of Utah ([Spencer et al., 1999](https://www.usenix.org/legacy/publications/library/proceedings/sec99/full_papers/spencer/spencer.pdf)).

[Loscocco's announcement](https://lkml.iu.edu/hypermail/linux/kernel/0012.2/0834.html) explains why Linux came next: its growing success and open development made it a good place to show that this could work in a mainstream system, and to improve the security of one that many people use.

Then came the distributions. Fedora Core 2, released in May 2004, came with a policy derived mostly from the NSA's example. It was widely seen as too strict, and it made many applications fail unexpectedly. For Fedora Core 3, in November 2004, only critical applications were confined, and that made it possible to leave SELinux on by default. RHEL 4 followed in February 2005 ([Morris, 2008, section 1.2](https://www.kernel.org/doc/ols/2008/ols2008v2-pages-101-114.pdf)).

The problem the NSA set out to solve, and the card that steps through it, open the next section, "How SELinux works: the big picture".

**Where it's used today.** On RHEL, enforcing is "the default, and recommended, mode of operation", with the targeted policy as the default policy ([Red Hat, "What is SELinux?"](https://www.redhat.com/en/topics/linux/what-is-selinux)).

**Where this lesson fits.** This reading follows the AppArmor lab `hardening-mac` in the module that `hardening-primer` opens, and comes before `hardening-selinux-guest`, where SELinux runs live. "Why this one is a reading" explains why it can't run in the usual lab containers.

## Before you start

- `hardening-primer`: how discretionary access control (the owner's permission bits) and mandatory access control (a system policy) stack in the Linux kernel.
- `hardening-mac`: confining a program with AppArmor's path-based profiles on `srv1`.

## How SELinux works: the big picture

### Where SELinux came from

Picture a mail server or a web server of the late 1990s that has to start as root. One bug in it, and an attacker who exploits that bug holds every right root has. Loscocco, of the NSA, and Stephen Smalley of NAI Labs set out why in their 2001 paper on SELinux.

Mainstream operating systems, Linux among them, relied on **discretionary access control (DAC)** alone: decisions based on nothing but the user's identity and who owns a file. Every program a user runs inherits all of that user's permissions.

And because DAC knows only two kinds of user, fully trusted administrators and untrusted everyone else, many services had to run with far more rights than their job needed, so a flaw in any one of them could give away the whole system.

The NSA's answer, announced as a prototype in 2000, was to **put a label on every process and object, and let one policy written by the system's security administrator decide every access, so that it can confine any process, including one running as root**. That label-and-policy model is the one this lesson teaches. Its design came from an architecture called **Flask** (the Introduction has the details).

Mandatory access control wasn't new in 2000. What was new was making it fit ordinary servers. Earlier systems were usually tied to one policy, multi-level security, which compares a person's clearance with a document's classification. That answers "may this officer read this secret file?". It says little about "may this web server change its own program files?", and the authors listed integrity, separation of duties and least privilege among the things it supported poorly.

Since no single policy would suit everybody, Flask **separates the policy from the code that enforces it**: one part of the kernel answers questions, and the parts that handle files, processes and sockets ask them ([Loscocco and Smalley, 2001, sections 1 and 2](https://www.usenix.org/legacy/publications/library/proceedings/usenix01/freenix01/full_papers/loscocco/loscocco.pdf)).

What this buys is reach: the same kernel can run a relaxed policy on one server and a strict one on the next. What it costs is that the policy becomes a large thing of its own, which somebody has to write and which you have to learn to read. The rest of this lesson is mostly about that cost.

```show
title: "One flaw, two kinds of access control"
text: "Step through the same compromised service under DAC alone, then with SELinux's labels on top."
simplifies: "One service and one attacker; the paper's other limits of DAC, and the history between the 2000 prototype and today's distributions, are left out."
stage:
  nodes:
    attacker: {at: [40, 130], kind: host, label: an attacker}
    svc: {at: [260, 30], kind: server, label: "a service, run as root"}
    kernel: {at: [480, 130], kind: server, label: the kernel}
    system: {at: [720, 130], kind: server, label: the rest of the system}
  links: [attacker-svc, svc-kernel, kernel-system]
tables:
  "a flaw in a service running as root":
    columns: [access control, decides by, the attacker gets]
    rows: []
simulate:
  - caption: "DAC alone: the kernel checks only the user's identity and the file's owner. The service runs as root, so root's rights are its rights (Loscocco and Smalley, 2001)."
    ports: {kernel:svc: {text: "DAC: who, owner", tone: info}}
    tables: {"a flaw in a service running as root": {set: [[DAC only, user identity and ownership, "(not yet attacked)"]]}}
  - caption: "An attacker exploits a flaw in the service. Every program inherits its user's permissions, so the attacker now has complete system access."
    send:
      - {from: attacker, to: svc, label: exploit, color: "#c92a2a"}
      - {path: [svc, kernel, system], label: anything root may, color: "#c92a2a", at: 0.8}
    ports: {system:kernel: {text: complete access, tone: bad}}
    tables: {"a flaw in a service running as root": {set: [[DAC only, user identity and ownership, complete system access]]}}
  - caption: "December 2000, SELinux: every process and object carries a label, and one system-wide policy decides, for root too (Loscocco's LKML post)."
    ports: {kernel:svc: {text: DAC + labels, tone: ok}, system:kernel: null}
    tables: {"a flaw in a service running as root": {set: [[DAC + SELinux, labels and one system policy, "(not yet attacked)"]]}}
  - caption: "In the end the same flaw gives the attacker only what the service's own label allows: the damage is confined, even though the process is root."
    send:
      - {from: attacker, to: svc, label: exploit, color: "#c92a2a"}
      - {path: [svc, kernel, system], label: outside its label, color: "#c92a2a", drop: policy denies, at: 0.8}
    ports: {svc:kernel: {text: confined, tone: ok}}
    tables: {"a flaw in a service running as root": {set: [[DAC + SELinux, labels and one system policy, only what its label allows]]}}
```

This lesson walks through the four parts you meet on an SELinux server:

- **Labels:** how to read a label and how the policy matches them.
- **Modes:** how to switch between blocking, logging only, and off—and what survives a reboot.
- **Adjustments:** how to fix wrong labels, flip built-in policy switches (booleans), and label network ports.
- **Denials:** how to read an Access Vector Cache (AVC) denial in the audit log, and pick the right fix.

## Why this one is a reading

Containers share the kernel of the host machine they run on. That means the lab containers can use only the security modules that the host kernel has enabled.

The Linux kernel exposes its active Linux Security Modules (LSMs) in a virtual file at `/sys/kernel/security/lsm`. On the PYITE virtual machine, which runs an Ubuntu kernel with AppArmor, reading that file shows which modules are active (measured in the PYITE virtual machine on 15 December 2026):

```text
$ cat /sys/kernel/security/lsm
lockdown,capability,landlock,yama,apparmor
```

- `cat /sys/kernel/security/lsm` prints the comma-separated list of security modules loaded in the running kernel.
- `apparmor` is present, and `selinux` is not, so nothing in the labs can run SELinux live.

Why does Linux have a list here at all, instead of one built-in system? Several security projects competed, and a general framework avoided choosing among them ([Wright et al., 2002, section 1](https://www.usenix.org/legacy/event/sec02/full_papers/wright/wright.pdf)). The benefit is that a distribution can pick the system that suits its users. The cost is the situation in this lesson: what you learn on one server may not be there on the next.

<details class="deeper"><summary>Going deeper: how a security module is asked</summary>

The framework places a question in the kernel's code just before an object is used: may this process do this to that object? The module answers yes or no. It sits that deep, instead of at the edge where programs call the kernel, because there the kernel has already turned a name into the real object, and nothing can be swapped between the check and the use.

The question normally comes last. If the kernel's own checks have already refused, the module isn't asked ([Wright et al., 2002, section 3](https://www.usenix.org/legacy/event/sec02/full_papers/wright/wright.pdf)). So a security module can normally only take rights away. It also explains a puzzle in troubleshooting: when the ordinary permissions refuse an access, there is no SELinux record of it, because SELinux never heard about it.

Small modules can run side by side, as the list above shows. For the large ones that was harder. In 2019, only one of SELinux, Smack and AppArmor could be active in a running kernel ([LWN, "LSM stacking and the future"](https://lwn.net/Articles/804906/)).

At the Linux Kernel 2.5 Summit, the NSA presented SELinux to the kernel's developers and said such support was needed in the mainline kernel. Other competing security projects existed too. Linus Torvalds appeared to accept that a general framework was needed, but favored new infrastructure that would avoid choosing among the competing projects, and the Linux Security Modules project built it ([Wright et al., 2002, section 1](https://www.usenix.org/legacy/event/sec02/full_papers/wright/wright.pdf)).

</details>

The `pyite/linux` container image confirms this too (measured in the `pyite/linux` image on 15 December 2026). Asking for your own SELinux context fails, and asking for process labels prints the container's AppArmor profile instead:

```text
$ id -Z
id: --context (-Z) works only on an SELinux-enabled kernel
$ ps -Z
LABEL                               PID TTY          TIME CMD
docker-default (enforce)              1 ?        00:00:00 sh
```

- `id -Z` asks for the current shell's security context (`-Z`, short for `--context`), and refuses because the kernel does not have SELinux enabled.
- `ps -Z` lists running processes with a `LABEL` column alongside the process ID (PID), terminal (`TTY`), CPU time (`TIME`), and command (`CMD`). Here `docker-default (enforce)` is the AppArmor profile the container engine applies to its containers, in enforce mode.

Every SELinux example in this lesson is therefore quoted from a primary source: the SELinux Project's SELinux Notebook or the SELinux manual pages. Each example names its source, and none of them was run in PYITE.

The next lab, `hardening-selinux-guest`, does run SELinux live: its server is a whole virtual machine with its own AlmaLinux kernel, booted inside the lab node, so it is not bound by the PYITE VM's kernel.

Here is where this lesson sits:

```mermaid
flowchart LR
  P["hardening-primer<br/>DAC and MAC"] --> M["hardening-mac<br/>AppArmor on srv1"]
  M --> R["hardening-reading-selinux<br/>(this lesson)"]
  R --> G["hardening-selinux-guest<br/>SELinux live in a guest VM"]
  G --> X["Red Hat family servers:<br/>SELinux, enforcing mode the default"]
```

## Labels on everything

### The security context

Think of a secure building where every staff member wears a badge and every room has a tag on the door. SELinux works the same way. It gives every **subject** (a running process) and every **object** (a file, directory, socket, or port) a **security context**, also called a **label**.

A security context is a short string of four fields separated by colons (SELinux Notebook, "Security Context"):

```text
user:role:type[:range]
```

| Field | What it is |
|---|---|
| `user` | The SELinux user, which is separate from the Linux login account; policy configuration maps Linux accounts to SELinux users |
| `role` | Which types the user may enter; files normally carry the generic role `object_r` |
| `type` | For a process, its **domain** (what it may do); for a file or port, its type (what may be done to it) |
| `range` (or `level`) | Sensitivity and categories, such as `s0`, used only when the policy enables Multi-Level Security (MLS) or Multi-Category Security |

On an ordinary server, almost every access decision comes down to the **type**. Policy rules pair a process's domain with an object's type, a model called **type enforcement**.

Why types, and not a rule for each program and each file? A server has a very large number of files, and most of them are alike: thousands of web pages need exactly the same treatment. A type names the *kind* of thing, so one rule covers them all, and a page created tomorrow is covered too as long as it gets the right type. The idea is older than SELinux. Its authors cite a 1985 paper by W. E. Boebert and R. Y. Kain for it ([Loscocco and Smalley, 2001](https://www.usenix.org/legacy/publications/library/proceedings/usenix01/freenix01/full_papers/loscocco/loscocco.pdf)).

The SELinux user is kept apart from the Linux account for a practical reason. The designers wanted the new controls to be completely independent of the existing ones, so that SELinux could be strict about its own user field without disturbing programs that change their Linux account ([Loscocco and Smalley, 2001, section 2.1](https://www.usenix.org/legacy/publications/library/proceedings/usenix01/freenix01/full_papers/loscocco/loscocco.pdf)).

For example, the SELinux Notebook ("Apache SELinux Support") shows this rule from the Apache web server's policy. It lets a process in the web server domain (`httpd_t`) check file metadata and read files of type `etc_t` (the type used for most files in `/etc`):

```text
allow httpd_t etc_t:file { getattr read };
```

Each piece of that rule answers one question:

| Part | Meaning |
|---|---|
| `allow` | Permit the action described by the rest of the line |
| `httpd_t` | Source domain: the running web server process |
| `etc_t` | Target type: the label on the file being accessed |
| `:file` | Object class: this rule applies to regular files (not directories or sockets) |
| `{ getattr read }` | Permissions granted: `getattr` (reading metadata such as size, owner, or timestamps) and `read` (reading the file's contents) |

Anything not allowed by a rule is refused. That holds even when the file's ordinary permissions—the discretionary access control (DAC) of module 26—would allow it. The policy is an allowlist: if no rule permits the action, SELinux denies it.

The lesson's own reasoning: that choice decides which way mistakes fall. If the policy's author forgets something, a program is refused, somebody notices, and there is a record of it. With a list of forbidden things, a forgotten entry would leave a hole that nobody sees. The price is the one administrators know well: a perfectly reasonable action can fail only because nobody had thought of it.

### Seeing labels

Standard Linux inspection tools add `-Z` to display SELinux contexts alongside their usual output: `ls -Z` for files, `ps -Z` for processes, and `id -Z` for your own shell.

A file's label is stored in an **extended attribute** named `security.selinux`. That attribute lives on the file's **inode**—its internal record on disk—not on its filename. Tools that read extended attributes, such as `getfattr`, show the exact same string. The SELinux Notebook ("Objects", "Labeling Extended Attribute Filesystems") shows both side by side:

```text
ls -Z myfile
-rw-r--r-- rch rch unconfined_u:object_r:user_home:s0 myfile
```

```text
getfattr -n security.selinux myfile
# file_name: myfile
security.selinux="unconfined_u:object_r:user_home:s0
```

- `ls -Z myfile` lists `myfile` with its SELinux context (`-Z`). In the output, `-rw-r--r--` is the ordinary DAC mode, `rch rch` are the owner and group, and `unconfined_u:object_r:user_home:s0` is the label (type `user_home`).
- `getfattr -n security.selinux myfile` reads a single named extended attribute (`-n security.selinux`) from `myfile`'s inode, returning the same label string.

For running processes, the SELinux Notebook ("Security Context") shows `ps -Z` (edited for clarity):

```text
LABEL                                       PID  TTY   CMD
unconfined_u:unconfined_r:unconfined_t      2539 pts/0 bash
unconfined_u:message_filter_r:ext_gateway_t 3134 pts/0 secure_server
```

- `ps -Z` prints each process's SELinux context in the `LABEL` column, followed by its process ID (`PID`), terminal (`TTY`), and command name (`CMD`).
- Notice that the interactive shell (`bash`) runs in `unconfined_t`, while `secure_server` is confined to the `ext_gateway_t` domain.

How did the server end up in its own domain when a shell started it? The program file has a label too. When a program starts, the kernel looks at the label of the process that starts it and the label of the program file, and the policy may name a new domain for that pair. Without such a rule, the domain stays the same ([Loscocco and Smalley, 2001, section 2.2](https://www.usenix.org/legacy/publications/library/proceedings/usenix01/freenix01/full_papers/loscocco/loscocco.pdf)). So a program file with the wrong label can leave a service in the wrong domain, even though the program itself is fine.

Leaving `bash` in `unconfined_t`—a domain the policy leaves almost unrestricted—is the design of the **targeted** policy shipped by default on Red Hat Enterprise Linux (RHEL) and Fedora (`selinux(8)`). Ordinary user programs run unconfined, while exposed services—such as the web server or name server—run in their own confined domains.

That design came out of a bad first experience: an earlier, stricter policy made many applications fail unexpectedly, and confining only critical applications made it possible to leave SELinux on by default ([Morris, 2008, section 1.2](https://www.kernel.org/doc/ols/2008/ols2008v2-pages-101-114.pdf)). The Fedora project describes the thinking: the programs that listen on the network are the doors and windows an attacker comes through, so lock those first ([Fedora wiki, "SELinux/Policies"](https://fedoraproject.org/wiki/SELinux/Policies)).

The trade-off is easy to state. A protection that stays on and covers the doors is worth more than a complete one that everybody switches off. But "SELinux is enforcing" doesn't mean that everything is confined, and a program you start from your own shell usually isn't.

```show
title: "The policy decides by type"
text: "Step through the labels a real enforcing AlmaLinux server gives its processes and files, then the web server's three requests from the lesson: each time, is there an allow rule for this domain and this file's type?"
simplifies: "Labels from a throwaway run on hardening-selinux-guest's AlmaLinux 9.9 guest (ps -eZ, matchpathcon, getsebool). The web server isn't installed there, but its policy and file labels are. Which accesses are allowed comes from the policy as the lesson describes it, not from that run; the DAC check is assumed to pass."
scene:
  type: table
  from: "hardening-selinux-guest guest (throwaway run): ps -eZ, matchpathcon, getsebool -a"
tables:
  "processes: domain (ps -eZ)":
    columns: [process, domain]
    rows:
      - [sshd, sshd_t]
      - [rsyslogd, syslogd_t]
      - [auditd, auditd_t]
      - [your shell, unconfined_t]
  "files: type (matchpathcon)":
    columns: [path, type, "httpd_t may read?"]
    rows:
      - [/etc/httpd/conf/httpd.conf, etc_t, "…"]
      - [/var/www/html/index.html, httpd_sys_content_t, "…"]
      - [/home/learner/notes.txt, user_home_t, "…"]
simulate:
  - caption: "Every process runs in a domain, the third field of its label. Each service has its own: sshd_t, syslogd_t, auditd_t. Your shell is unconfined_t, which the targeted policy leaves almost unrestricted."
    mark: {"processes: domain (ps -eZ)": {your shell: muted, sshd: info, rsyslogd: info}}
  - caption: "Every file gets a type from its path: matchpathcon prints the label the policy gives a path. The web server, in domain httpd_t, reads its configuration, of type etc_t. A rule allows httpd_t to read etc_t files, so it goes ahead."
    tables: {"files: type (matchpathcon)": {set: [[/etc/httpd/conf/httpd.conf, etc_t, "yes: a rule allows it"]]}}
    mark: {"files: type (matchpathcon)": {/etc/httpd/conf/httpd.conf: ok}}
  - caption: "A page under /var/www/html is labeled httpd_sys_content_t, the type for web content, which the web server's rules let it read. Allowed."
    tables: {"files: type (matchpathcon)": {set: [[/var/www/html/index.html, httpd_sys_content_t, "yes: web content"]]}}
    mark: {"files: type (matchpathcon)": {/etc/httpd/conf/httpd.conf: null, /var/www/html/index.html: ok}}
  - caption: "A file in a home folder is user_home_t. No rule lets httpd_t read it: the switch that would, the boolean httpd_read_user_content, is off on this server. Denied, whatever the file's mode, and logged as an AVC record."
    tables: {"files: type (matchpathcon)": {set: [[/home/learner/notes.txt, user_home_t, "no: denied, logged"]]}}
    mark: {"files: type (matchpathcon)": {/var/www/html/index.html: null, /home/learner/notes.txt: bad}}
  - caption: "Three requests, one question each time: is there an allow rule for this domain and this type? The path only matters because it gave the file its label; the label decides."
```

```quiz
question: "A file's mode is rw-r--r--, so every account may read it, but its SELinux type is one the web server's domain has no rule for. The web server, running as root, tries to read it. What happens?"
choices:
  - text: "Denied: the DAC check passes, but SELinux finds no rule and refuses"
    correct: true
    why: "Both checks must say yes. Root and the open mode get it past DAC, but the policy only allows what a rule lists, and nothing lists this type for this domain."
  - text: "Allowed: root bypasses SELinux like it bypasses file permissions"
    why: "Root skips the DAC check. The SELinux policy is a separate check that confines a domain whatever Linux account it runs as."
  - text: "Allowed, because the file's mode lets everyone read it"
    why: "The mode is DAC, only the first of the two checks. SELinux decides by the type, and a missing rule is a refusal."
```

## Enforcing, permissive, disabled

SELinux runs in one of three modes (SELinux Notebook, "SELinux Permissive and Enforcing Modes"; `selinux(8)`):

- **Enforcing:** the policy is loaded and enforced. Denials are blocked and logged.
- **Permissive:** the policy is loaded, but nothing is blocked. Actions that *would* be denied are allowed and logged. This is SELinux's counterpart to AppArmor's complain mode, used to test a policy or collect denials.
- **Disabled:** no policy is loaded at all.

One subtlety noted in `selinux(8)`: permissive mode can log a different set of denials than enforcing mode. In enforcing mode, a program often stops at its very first refusal, or falls back to a less privileged path. In permissive mode it keeps going and may trigger later denials you wouldn't otherwise see.

That is also what makes permissive mode useful. Picture a new service that needs five things the policy doesn't allow. Under enforcing you find them one at a time: fix, restart, fail again. Under permissive one run can show you all five. In exchange, nothing is protected while you look, and the log also fills with accesses that the service should never get. Treat it as a measuring tool with an end date.

### Two places, two lifetimes

The SELinux mode is controlled in two places. Knowing which one is temporary and which survives a reboot prevents surprises:

| Where | What it controls | How long it lasts |
|---|---|---|
| `setenforce Enforcing` or `setenforce Permissive` (also `1` and `0`) | The running system right now (`1` = enforcing, `0` = permissive) | Until the next reboot |
| `SELINUX=` in `/etc/selinux/config` (`enforcing`, `permissive`, or `disabled`) | The mode chosen at boot | Until someone edits the file |

`getenforce` prints the current running mode. `sestatus` prints a fuller summary that shows both modes side by side. For example, `sestatus(8)` illustrates a server that someone switched to permissive mode by hand while its boot configuration still demands enforcing mode (tabs shown as spaces):

```text
> sestatus
SELinux status:              enabled
SELinuxfs mount:             /selinux
SELinux root directory:      /etc/selinux
Loaded policy name:          targeted
Current mode:                permissive
Mode from config file:       enforcing
Policy MLS status:           enabled
Policy deny_unknown status:  allow
Memory protection checking:  actual (secure)
Max kernel policy version:   26
```

The six lines you check most often in `sestatus` output are:

| Status field | Value here | What it means |
|---|---|---|
| `SELinux status` | `enabled` | SELinux is active in the kernel |
| `SELinux root directory` | `/etc/selinux` | Where the policy files live |
| `Loaded policy name` | `targeted` | Only targeted services are confined |
| `Current mode` | `permissive` | Switched temporarily right now |
| `Mode from config file` | `enforcing` | Will return to enforcing on reboot |
| `Policy MLS status` | `enabled` | Multi-Level Security support is on |

At the next boot, that server becomes enforcing again. `setenforce` can only switch between enforcing and permissive (`setenforce(8)`). Entering or leaving disabled mode requires a reboot.

`selinux(8)` warns that setting `SELINUX=disabled` in `/etc/selinux/config` is deprecated and may not fully disable SELinux on newer kernels. The recommended way to disable it is the kernel boot parameter `selinux=0`.

Turning SELinux back on after running without it creates a common headache. Files created while SELinux was disabled have no labels, so the filesystem ends up mislabeled (`selinux(8)`). The clean way to relabel the entire filesystem is to create an empty flag file at `/.autorelabel` and reboot.

This is why "switch it off for now" costs more than it seems. Permissive mode keeps the labels up to date, so going back is a single command. Disabled mode stops the bookkeeping, and each file created meanwhile is a small debt that the relabel has to pay. A file with no label isn't harmless either: the policy's rules name types, so a file without a proper one can be out of reach for the very service that needs it.

If you only need to troubleshoot one service, you do not have to put the whole host into permissive mode. Running `semanage permissive -a <domain>` marks just that single domain as permissive while every other service stays enforcing (SELinux Notebook, "Modes"): `semanage` manages policy settings, `permissive` targets the permissive-domains list, `-a` adds an entry, and `<domain>` is the service's type (such as `httpd_t`).

```quiz
question: "On a RHEL server an administrator ran setenforce 0 (switching to permissive mode) to test something and forgot about it. /etc/selinux/config says SELINUX=enforcing. What happens at the next reboot?"
choices:
  - text: "The server boots in enforcing mode again"
    correct: true
    why: "setenforce changes only the running system. The configuration file decides the mode at boot, and it still says enforcing."
  - text: "It stays permissive, because setenforce changes the configuration"
    why: "setenforce doesn't touch /etc/selinux/config. That's why sestatus can show a current mode that differs from the mode from the config file."
  - text: "SELinux is disabled until someone relabels the file system"
    why: "Permissive mode still has the policy loaded and labels kept; only disabled mode stops labeling, and nothing here set disabled."
```

## Wrong labels, and putting them right

### Where a file's label comes from

Every SELinux policy includes a map of **file contexts**: path patterns paired with the label files at those paths should carry. When a system is installed or relabeled, every file gets the label its path matches. After that, a newly created file usually inherits the label of its parent directory.

So SELinux does use paths, but only to hand out labels. Once a file has its label, the path no longer matters for the decision. The 2001 prototype already worked like this: a program set the first labels from a file of path patterns, and could be run again to put them back to a known state ([Loscocco and Smalley, 2001, section 3.2](https://www.usenix.org/legacy/publications/library/proceedings/usenix01/freenix01/full_papers/loscocco/loscocco.pdf)).

A copied file and a moved file end up differently because the label belongs to the file and not to its name. The designers tied it to the inode, so that changing names in a directory doesn't change any labels ([Loscocco and Smalley, 2001, section 3.2](https://www.usenix.org/legacy/publications/library/proceedings/usenix01/freenix01/full_papers/loscocco/loscocco.pdf)). That is a strength when somebody gives a protected file a second name: the label, and so the decision, stays the same. It is a nuisance when you *wanted* the file to become something else by moving it.

That leads to an important difference between copying and moving a file (SELinux Notebook, "Objects", "Copying and Moving Files"):

- **Copying** creates a brand-new file, so it takes the label of the destination directory.
- **Moving** only renames the directory entry. The file keeps the same inode—and therefore keeps its old label.

The SELinux Notebook ("Objects", "Copying and Moving Files") demonstrates this by copying one file and moving another into `/usr/message_queue/in_queue`, a directory labeled `in_queue_t`:

```text
# The target directory (/usr/message_queue/in_queue) is labeled "in_queue_t".
# The results of "ls -Z" on the target directory are:
#
-rw-r--r-- root root unconfined_u:object_r:in_queue_t copied-file
-rw-r--r-- root root unconfined_u:object_r:unconfined_t moved-file
```

Both files sit in the same directory with identical DAC permissions (`-rw-r--r-- root root`), yet `ls -Z` shows different types: `copied-file` inherited `in_queue_t` from the destination directory, while `moved-file` kept its original `unconfined_t` type.

This is the classic SELinux surprise on web servers. An administrator drafts a web page in their home folder and moves it into the website folder with `mv`. The web server immediately fails to read it because the file still carries the home folder's type (`user_home_t`), which the web server's domain may not read. Ordinary file permissions look completely fine—`ls -l` shows nothing wrong—and only `ls -Z` reveals the mismatch.

### Restoring labels to match the policy

`restorecon` resets a file's label to whatever the active policy's file contexts say its path should have (`restorecon(8)`). By default it updates only the type. Common options let you control how wide and how visible the change is:

| Option | What it does |
|---|---|
| `-R` | Walk a directory tree recursively, relabeling everything inside |
| `-v` | Print each label change so you can see what was updated |
| `-n` | Dry run: change nothing (combine `-n -v` to preview what would change) |
| `-F` | Force a full context reset (user, role, type, and range), not just the type |

Running `restorecon -v` on the moved web page gives it the website folder's type, prints the change, and lets the web server read it again.

Another tool, `chcon`, sets a label directly by hand. Because `chcon` does not update the policy's file-context map, the next `restorecon` or full relabel usually overwrites it (see the exception below). Use `chcon` only for quick tests, not permanent fixes.

The 2001 paper describes the same trap: labels changed while the system runs are lost at the next reset, unless the file of patterns is updated as well ([Loscocco and Smalley, 2001, section 3.2](https://www.usenix.org/legacy/publications/library/proceedings/usenix01/freenix01/full_papers/loscocco/loscocco.pdf)). Think of the policy's map as the plan and the labels on disk as the building. A change made only to the building disappears the next time somebody compares it with the plan.

<details class="deeper"><summary>Going deeper: types that a reset leaves alone</summary>

There is an exception. The policy keeps a list of **customizable** types, meant for labels an administrator may set by hand. By default, a reset doesn't touch a file that carries one of them. Only the forced reset in the table above does ([restorecon(8)](https://github.com/SELinuxProject/selinux/blob/main/policycoreutils/setfiles/restorecon.8)). So if a reset prints nothing and the label still looks wrong, check whether the file's current type is on that list. The list is a file in the policy's own folder, and it can differ from one distribution to another.

</details>

### Teaching the policy a new path

Sometimes you store web content in a custom directory the policy doesn't know about, such as `/web`. Fixing that permanently takes two steps: add a file-context rule to the policy, then apply it to the files on disk. The `semanage-fcontext(8)` manual page gives this example:

```text
Add file-context httpd_sys_content_t for everything under /web
# semanage fcontext -a -t httpd_sys_content_t "/web(/.*)?"
# restorecon -R -v /web
```

Here is what each command and option does:

| Command / argument | Meaning |
|---|---|
| `semanage fcontext` | Manage the policy's file-context mapping rules |
| `-a` | Add a new rule |
| `-t httpd_sys_content_t` | Assign the type `httpd_sys_content_t` (web server content) |
| `"/web(/.*)?"` | Regular expression matching `/web` itself and everything beneath it (an optional `/` followed by any characters), quoted so the shell does not expand it |
| `restorecon -R -v /web` | Relabel `/web` and everything inside it (`-R`) to match the new rule, printing each change (`-v`) |

As `semanage-fcontext(8)` reminds you, `semanage` only updates the rulebook; `restorecon` is what actually relabels the files already sitting there.

The pattern in quotes covers the folder and everything below it for a reason. The policy compares a pattern with the *whole* path, from the first character to the last ([selabel_file(5)](https://github.com/SELinuxProject/selinux/blob/main/libselinux/man/man5/selabel_file.5)). A pattern with only the folder's name would match the folder and none of the files in it.

```show
title: "A moved page the web server can't read"
text: "Step through a page written in a home folder, moved into /web, refused, and fixed."
simplifies: "The labels' user and range fields are left out; /web is assumed to have the semanage fcontext rule above already."
stage:
  nodes:
    admin: {at: [60, 60], icon: "🧑", label: "admin's shell"}
    home: {at: [60, 240], icon: "📁", label: "/home/admin"}
    web: {at: [330, 240], icon: "📁", label: "/web"}
    httpd: {at: [600, 240], kind: server, label: "httpd (httpd_t)"}
  links:
    - admin-home
    - home-web
    - admin-web
    - web-httpd
tables:
  "index.html":
    columns: [where, type, "httpd may read?"]
    rows: []
simulate:
  - caption: "The admin writes index.html in their home folder. A new file there gets the home folder's type."
    send: [{from: admin, to: home, label: "write index.html", color: "#1c7ed6"}]
    tables: {"index.html": {set: [["/home/admin", "user_home_t", "no"]]}}
  - caption: "mv into /web. A move changes only the name; the label stays in the inode, so the file is still user_home_t."
    send: [{from: home, to: web, label: "mv", color: "#1c7ed6"}]
    tables: {"index.html": {set: [["/web", "user_home_t", "no"]]}}
  - caption: "The web server asks for the page. The mode allows it, but httpd_t has no rule for user_home_t: denied, with an AVC record in the audit log."
    send: [{from: httpd, to: web, label: "read index.html", color: "#e8590c"}]
    ports: {web:httpd: {text: "denied", tone: bad}}
  - caption: "restorecon -v /web/index.html resets the file's label to the type the policy's file contexts give paths under /web, and prints the change."
    send: [{from: admin, to: web, label: "restorecon -v", color: "#2b8a3e"}]
    ports: {web:httpd: null}
    tables: {"index.html": {set: [["/web", "httpd_sys_content_t", "yes"]]}}
  - caption: "The web server asks again, and the policy allows httpd_t to read web content. The lesson: mv carries a file's old label with it (a copy would have taken /web's type), so after moving files into place, run restorecon."
    send: [{from: httpd, to: web, label: "read index.html", color: "#2b8a3e"}]
    ports: {web:httpd: {text: "allowed", tone: ok}}
```

```quiz
question: "An administrator fixes a page's label with chcon, and a month later a full relabel runs. What happens to the page?"
choices:
  - text: "It gets the label from the policy's file contexts again, which may undo the fix"
    correct: true
    why: "A relabel, like restorecon, usually applies the file context rules. A chcon label isn't in them, so the lasting fix is a semanage fcontext rule followed by restorecon."
  - text: "It keeps the chcon label, because labels are stored in the file's inode"
    why: "Labels are stored with the file, but a relabel rewrites them from the policy's file contexts, which is exactly what it's for."
  - text: "Nothing, because a relabel only touches files that have no label"
    why: "restorecon and a full relabel also correct files that already have a label. By default they reset only the type, and leave files with a customizable type alone."
```

## Booleans: switches the policy already has

Default policies cover the common case, but real servers vary. One web server needs to send mail; another needs to connect to a remote database. Rather than forcing every administrator to write custom rules, SELinux policies include **booleans**: named on/off switches built into the policy as if-then-else rules (`semanage-boolean(8)`). Flipping a boolean turns a ready-made group of rules on or off.

James Morris, an SELinux developer, wrote in 2008 that booleans let policy features be switched on or off without reloading the policy, that the feature was first meant for small systems, but that users' reports showed something more general: administrators kept adjusting the same applications in the same few ways. A boolean offers such an adjustment as a switch, and you need no knowledge of the policy language to use it ([Morris, 2008, section 2.1](https://www.kernel.org/doc/ols/2008/ols2008v2-pages-101-114.pdf)).

The limit follows from the same idea. A boolean is a whole group of rules chosen by the policy's author, so it may open more than your one case needs. Read its description first, and ask whether you want that everywhere on the server.

`getsebool` checks a boolean's state (`getsebool -a` lists every boolean on the system), and `setsebool` changes it. The SELinux Notebook ("Hardening SELinux") shows one being checked, changed temporarily, and then saved permanently:

```text
# Check current status:
getsebool mozilla_execstack
mozilla_execstack --> on

# Change temporarily:
setsebool mozilla_execstack=off

# Write to persistent policy on disk:
setsebool -P mozilla_execstack=off
```

- `getsebool mozilla_execstack` prints the boolean's name and current state (`on` or `off`).
- `setsebool mozilla_execstack=off` turns the boolean off in the running kernel only; it reverts at the next reboot.
- `setsebool -P mozilla_execstack=off` adds `-P` (persistent) to write the new value to the policy on disk so it survives a reboot (`setsebool(8)`), just as `/etc/selinux/config` does for the mode.

`semanage boolean` makes the same persistent change. The `semanage-boolean(8)` manual page gives the example of allowing the web server to send mail:

```text
# semanage boolean -m --on httpd_can_sendmail
```

- `semanage boolean`: manage policy booleans.
- `-m`: modify an existing boolean.
- `--on`: turn the boolean on persistently (use `--off` to turn it off).
- `httpd_can_sendmail`: the boolean name.

Running `semanage boolean -l -C` lists (`-l`) only the booleans modified locally (`-C`, local customizations)—a quick way to see what previous administrators changed.

## Port labels: who may listen where

Network ports carry SELinux types too. A confined service may listen on a port only if its domain is allowed `name_bind` for that port's type, and it may connect out only to ports its domain is allowed `name_connect` (SELinux Notebook, "Network Support").

For example, the web server domain (`httpd_t`) may listen on ports labeled `http_port_t`. If you configure the web server to listen on an unusual port, SELinux refuses the bind—even if nothing else uses that port.

Why should a security system care about port numbers? Because clients trust them. Whatever answers on the mail port is taken for the mail server. The lesson's own reasoning is that this check does two jobs: it stops a service that has been taken over from posing as another one, and it stops it from quietly opening an extra port for the attacker to come back through. A port has no file to carry a label, so its label is stored in the policy itself. That is why the fix is a policy command and not a relabel.

`semanage port -l` lists all existing port labels, and `semanage port -a` adds a new one. The `semanage-port(8)` manual page gives two everyday examples:

```text
Allow Apache to listen on tcp port 81 (i.e. assign tcp port 81 label http_port_t, which apache is allowed to listen on)
# semanage port -a -t http_port_t -p tcp 81
Allow sshd to listen on tcp port 8991 (i.e. assign tcp port 8991 label ssh_port_t, which sshd is allowed to listen on)
# semanage port -a -t ssh_port_t -p tcp 8991
```

Each option specifies one part of the mapping:

| Option / argument | Meaning |
|---|---|
| `semanage port` | Manage network port type mappings |
| `-a` | Add a new port mapping |
| `-t http_port_t` / `-t ssh_port_t` | The SELinux port type to assign |
| `-p tcp` | The transport protocol (`tcp` for Transmission Control Protocol (TCP), or `udp`) |
| `81` / `8991` | The port number to label |

That second example connects directly to module 32's Secure Shell (SSH) server lab (`hardening-ssh-server`), where you configure `sshd_config`. On a RHEL server, changing the `Port` setting in `sshd_config` is not enough by itself: you must also label the new port as `ssh_port_t`, or SELinux blocks `sshd` from binding to it.

One detail from the SELinux Notebook: the `name_bind` check applies only to ports outside the local (ephemeral) port range—the range the kernel picks temporary client ports from.

The Notebook doesn't say why. The lesson's own reading is that a service configured on a very high port may work without any port label, and then fail when somebody moves it to a lower one.

```quiz
question: "On a RHEL server, the web server's configuration is changed to listen on port 8085, and the restart fails with a permission error although nothing uses that port. Which fix keeps SELinux enforcing and gives the web server nothing more than it needs?"
choices:
  - text: "Label the port: semanage port -a -t http_port_t -p tcp 8085"
    correct: true
    why: "The web server's domain may bind only to ports of type http_port_t. Giving 8085 that type lets it listen there, and changes nothing else."
  - text: "setenforce 0, then restart the web server"
    why: "That turns off enforcement for every service on the host to fix one port, and the problem comes back at the next boot."
  - text: "chmod the web server's binary so it can bind to any port"
    why: "File permissions don't decide which ports a domain may bind; the port's SELinux type does."
```

## Reading an AVC denial

### Where denials go

SELinux caches policy decisions in its **Access Vector Cache (AVC)** so the kernel does not have to re-evaluate the same rule on every access. When SELinux refuses an action, the kernel logs an **AVC** record.

The cache was part of the design from the start. The Flask authors wanted the policy to be consulted for *every* security decision, and used a cache of answers to do that without slowing the system down much ([Spencer et al., 1999](https://www.usenix.org/legacy/publications/library/proceedings/sec99/full_papers/spencer/spencer.pdf)). A cache raises a question of its own: what if the policy changes? Then the cache is told, and old answers don't live on ([Loscocco and Smalley, 2001, section 2.4](https://www.usenix.org/legacy/publications/library/proceedings/usenix01/freenix01/full_papers/loscocco/loscocco.pdf)). For you, this means that a change to a boolean or a rule usually takes effect without restarting the service.

An empty search doesn't always mean that SELinux is innocent. Some refusals are known, frequent and harmless, and the policy can mark them as not worth logging, to keep the log readable ([SELinux Notebook, "Access Vector Rules"](https://github.com/SELinuxProject/selinux-notebook/blob/main/src/avc_rules.md)). Such a refusal still happens. It just leaves no record.

If the audit daemon is running, those records go to `/var/log/audit/audit.log`; otherwise they go to the system log (SELinux Notebook, "Auditing SELinux Events"). Running `ausearch -m AVC -ts recent` filters the audit log for denials (`ausearch(8)`): `-m AVC` matches only records of type `AVC`, and `-ts recent` limits the search to the last ten minutes.

### Field by field

Here is a sample denial from the SELinux Notebook ("Auditing SELinux Events"), shown with the companion `SYSCALL` (system call—the request the program made to the kernel) record written alongside it (wrapped as in the source):

```text
type=AVC msg=audit(1243332701.744:101): avc: denied { getattr }
for pid=2714 comm="ls" path="/usr/lib/locale/locale-archive" dev=dm-0
ino=353593 scontext=system_u:object_r:unlabeled_t:s0
tcontext=system_u:object_r:locale_t:s0 tclass=file
type=SYSCALL msg=audit(1243332701.744:101): arch=40000003
syscall=197 success=yes exit=0 a0=3 a1=553ac0 a2=552ff4 a3=bfc5eab0
items=0 ppid=2671 pid=2714 auid=0 uid=0 gid=0 euid=0 suid=0 fsuid=0
egid=0 sgid=0 fsgid=0 tty=pts1 ses=1 comm="ls" exe="/bin/ls"
subj=system_u:object_r:unlabeled_t:s0 key=(null)
```

Read an AVC record like a sentence: *who* tried to do *what* to *which object*, and what were both of their labels?

| Field | Here | Meaning |
|---|---|---|
| `msg=audit(…:101)` | time and serial 101 | Links this AVC line to the `SYSCALL` record with the same serial number |
| `avc: denied { getattr }` | `getattr` | The permission refused (or `granted` when policy logs allowed actions) |
| `pid`, `comm` | 2714, `ls` | The process ID and program name |
| `path`, `dev`, `ino` | the locale archive | The file involved |
| `scontext` | `…:unlabeled_t:s0` | The **source** context: the process's label |
| `tcontext` | `…:locale_t:s0` | The **target** context: the object's label |
| `tclass` | `file` | The kind of object |
| `permissive` | (absent here) | On Linux 4.17 and later, notes whether permissive mode let the action through |

The `SYSCALL` record fills in what the AVC line leaves out: the program's full executable path (`exe`) and the Linux user and group numbers it ran under. Watch out for unusual types in either context—`selinux(8)` notes that `file_t` in an error message usually points to serious filesystem labeling trouble.

### From a denial to a fix

Once you have the source type, target type, object class, and refused permission, check fixes in this order:

1. **Wrong label?** If the target's type does not match what its path should carry, the file was moved or labeled by hand. Fix it with `restorecon`, or register the new path with `semanage` and then run `restorecon`.
2. **Existing boolean?** If the policy already has a switch for this behavior (such as a web server sending mail or talking to a database), turn that boolean on persistently with `setsebool` or `semanage`.
3. **Port label?** If `name_bind` or `name_connect` was denied on a port, assign the right port type with `semanage`.
4. **New policy, last.** Only if none of the above fits should you write a small local policy module.

The lesson's order goes from the narrowest change to the widest. A corrected label changes one file. A boolean turns on rules that the policy's author has already thought through. A port label changes one number. A new rule changes what a whole domain may do to a whole type, everywhere on the server, and from then on it is yours to maintain. Remember too what a denial is evidence of. It shows that a program *tried* something, not that it should be allowed to.

Two helper tools make reading denials easier:

- **`audit2why`** (the same as `audit2allow -w`, where `-w` means "why") translates raw audit records into plain explanations of why the access was refused (`audit2allow(1)`).
- **`sealert -a /var/log/audit/audit.log`** (from the `setroubleshoot` package) analyzes (`-a`) the specified audit log file and prints a readable report to standard output (`sealert(8)`).

`audit2allow` can also generate `allow` rules directly from denials. Its manual page warns that those rules can be too broad and must be reviewed carefully. Generating a rule from a wrong-label denial does not fix the mistake—it teaches the policy to accept it everywhere.

```show
title: "From a denial to the right fix"
text: "One denial, run for real: a page moved from a home folder into the website folder, the web server refused, and the administrator reading the record before choosing a fix."
simplifies: "Long lines are folded at 90 characters with fold. The audit daemon writes the record to /var/log/audit/audit.log; ausearch reads it from there."
scene: {type: terminal, host: "root@alma: /root", prompt: "#", from: "pyite/vmguest dev build: AlmaLinux 9.9 guest, httpd 2.4.62, targeted policy 38.1.86 (Dec 22 run)"}
simulate:
  - caption: "SELinux is enforcing: denials are refused, not just logged."
    run:
      cmd: getenforce
      out: Enforcing
      hl: {"Enforcing": info}
  - caption: "A page written in a user's home folder gets that folder's type, user_home_t."
    run:
      cmd: ls -Z /home/learner/index.html
      out: unconfined_u:object_r:user_home_t:s0 /home/learner/index.html
      hl: {"user_home_t": info}
  - caption: "It is moved into the website folder. A move keeps the file's label."
    run:
      cmd: mv /home/learner/index.html /var/www/html/
  - caption: "In its new place it is still user_home_t."
    run:
      cmd: ls -Z /var/www/html/index.html
      out: unconfined_u:object_r:user_home_t:s0 /var/www/html/index.html
      hl: {"user_home_t": warn}
  - caption: "The web server answers 403 Forbidden: the file's ordinary permissions allow it, SELinux doesn't."
    run:
      cmd: curl -s -o /dev/null -w "%{http_code}\n" http://localhost/index.html
      out: "403"
      hl: {"403": bad}
  - caption: "ausearch finds the AVC record. Read it as a sentence: httpd, in domain httpd_t (scontext), was denied read on a file (tclass) labeled user_home_t (tcontext)."
    run:
      cmd: ausearch -m AVC -ts recent | grep type=AVC | fold -s -w 90
      out: |
        type=AVC msg=audit(1797961834.520:261): avc:  denied  { read } for  pid=1100 comm="httpd" 
        name="index.html" dev="vda3" ino=25436150 scontext=system_u:system_r:httpd_t:s0 
        tcontext=unconfined_u:object_r:user_home_t:s0 tclass=file permissive=0
      hl: {"denied  { read }": bad, "httpd_t": info, "user_home_t": warn, "tclass=file": info}
  - caption: "audit2why suggests a boolean, httpd_read_user_content. It would make the page load, but by letting the web server read files labeled as user content everywhere, not just this one."
    run:
      cmd: ausearch -m AVC -ts recent | audit2why | fold -s -w 90
      out: |
        type=AVC msg=audit(1797961834.520:261): avc:  denied  { read } for  pid=1100 comm="httpd" 
        name="index.html" dev="vda3" ino=25436150 scontext=system_u:system_r:httpd_t:s0 
        tcontext=unconfined_u:object_r:user_home_t:s0 tclass=file permissive=0

        	Was caused by:
        	The boolean httpd_read_user_content was set incorrectly. 
        	Description:
        	Allow httpd to read user content

        	Allow access by executing:
        	# setsebool -P httpd_read_user_content 1
      hl: {"setsebool -P httpd_read_user_content 1": warn}
  - caption: "The first question in the fix order is a wrong label. matchpathcon prints the type the policy wants for this path: httpd_sys_content_t, not user_home_t."
    run:
      cmd: matchpathcon /var/www/html/index.html
      out: "/var/www/html/index.html\tsystem_u:object_r:httpd_sys_content_t:s0"
      hl: {"httpd_sys_content_t": ok}
  - caption: "restorecon -v puts the policy's label back on the file, and says what it changed."
    run:
      cmd: restorecon -v /var/www/html/index.html | fold -s -w 90
      out: |
        Relabeled /var/www/html/index.html from unconfined_u:object_r:user_home_t:s0 to 
        unconfined_u:object_r:httpd_sys_content_t:s0
      hl: {"httpd_sys_content_t": ok}
  - caption: "The page loads. One file fixed, no boolean turned on, and the policy is as strict as it was."
    run:
      cmd: curl -s http://localhost/index.html
      out: hello from the page
      hl: {"hello from the page": ok}
```

```quiz
question: "An AVC record shows scontext …:httpd_t:…, tcontext …:user_home_t:…, tclass file, denied { read }, for a file under the website folder. A colleague suggests piping it to audit2allow and loading the module. Why is that the wrong fix?"
choices:
  - text: "The file has the wrong label; a new rule would let the web server read home folder files everywhere"
    correct: true
    why: "The record shows a file of the home folder's type where web content should be. restorecon fixes the one file; an allow rule for httpd_t on user_home_t opens every home folder to the web server."
  - text: "audit2allow only works in permissive mode"
    why: "It reads denials from the log whatever the mode. The problem is what its rule would allow, not whether it runs."
  - text: "Nothing is wrong: audit2allow writes the narrowest rule that fixes the denial"
    why: "It writes a rule for exactly the types in the record, and here the target type is the mistake. Its manual page warns its suggestions can be broader than needed."
```

## SELinux and AppArmor side by side

Both systems plug into the Linux Security Module framework. Both log refusals, and both offer a testing mode that logs without blocking. The big difference is what their rules name.

| | SELinux | AppArmor |
|---|---|---|
| A rule names | Types: labels stored on files, processes, and ports | Paths, inside a profile for one program |
| Labels on disk | Yes, in each file's `security.selinux` attribute; needs a relabel after running disabled | None; the SELinux Notebook calls AppArmor pathname-based, needing no labeling |
| Scope | One policy for the whole system; with the targeted policy, chosen services are confined | One profile per program; programs without a profile run unconfined (kernel AppArmor docs) |
| A file moved to a new path | Keeps its label, so the same rules apply as before the move | Falls under the rules for its new path |
| Test mode | Permissive (whole system, or one domain) | Complain (per profile) |
| Adjusting without new policy | Booleans, file-context rules, port labels | Editing the program's profile |
| Default on | RHEL, CentOS Stream, Fedora | Debian (since Debian 10), Ubuntu |

Neither system is "the secure one." SELinux can label resources that paths cannot name, such as ports and processes, and its labels follow the data. That makes it thorough, and it also makes mislabeled files its most common failure.

AppArmor is simpler to read and write one program at a time. However, because its rules follow names, the same file reached through a different path can be treated differently. Whichever system your server runs, the habit is the same: leave it on, read the denial, and fix the root cause instead of turning protection off.

The two camps argued this in public when AppArmor was proposed for the kernel in 2006. Critics said that a name isn't the file, and that only a label on the object itself is a sound basis for a rule.

AppArmor's supporters said they weren't trying to control every interaction on the system, only to put a lid on programs that might be taken over, with rules an ordinary administrator can manage. LWN's report added the other half of the comparison: keeping labels correct is a challenge of its own ([LWN, "The AppArmor debate begins"](https://lwn.net/Articles/181508/)). Linux ended up with both, which is what the security module framework was made for.

```quiz
question: "On an SELinux server and on an AppArmor server, an administrator moves a data file from a service's allowed folder into a folder the service isn't allowed. What does each system decide for the service?"
choices:
  - text: "SELinux still allows it, since the file kept its label; AppArmor refuses it, since the new path isn't in the profile"
    correct: true
    why: "SELinux decides by the label stored with the file, which a move keeps. AppArmor decides by the path, and the new path isn't in the service's profile."
  - text: "Both refuse it, because the file is now in a forbidden folder"
    why: "Only AppArmor's rules name folders. SELinux looks at the file's own label, which the move didn't change."
  - text: "Both allow it, because the file itself didn't change"
    why: "That holds for SELinux, whose label stayed. AppArmor matches the new path against the profile, and it isn't there."
```

## Summary

- SELinux decides by labels on processes, files and ports, not by paths; paths are used only to hand out labels.
- The type field does almost all the work: a rule pairs a process's domain with an object's type, and anything no rule allows is refused, for root too.
- The permission bits are checked first. When they refuse, SELinux is normally not asked, so there is no SELinux record.
- The setenforce command changes the mode until the next reboot; the configuration file decides the mode at boot. Permissive mode logs without blocking.
- A copied file takes the label of its new folder, and a moved file keeps its old one. The restorecon command puts back what the policy's file contexts say.
- Booleans switch ready-made groups of rules, and port labels say which domain may listen where. Neither needs a new policy.
- Read a denial as a sentence: who, with which label, tried to do what, to which object, with which label.
- Look for the narrowest fix first: the label, then a boolean, then a port label, and a new rule last.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Security context (label) | The string user, role, type and range that SELinux puts on every process and object | The security context |
| Type enforcement | Rules that pair a process's domain with an object's type | The security context |
| Domain | The type of a process, which decides what it may do | The security context |
| Targeted policy | The default on RHEL and Fedora: confines exposed services, leaves users' programs mostly free | Seeing labels |
| Enforcing | Refuses what the policy doesn't allow, and logs it | Enforcing, permissive, disabled |
| Permissive | Logs what would be refused, and blocks nothing | Enforcing, permissive, disabled |
| File contexts | The policy's map from path patterns to the labels files there should carry | Where a file's label comes from |
| Customizable type | A type that a label reset leaves alone unless it is forced | Restoring labels to match the policy |
| Boolean | A named on/off switch for a group of rules already in the policy | Booleans: switches the policy already has |
| Port label | The SELinux type of a network port, stored in the policy | Port labels: who may listen where |
| AVC denial | The log record of a refused access, named after SELinux's cache of decisions | Where denials go |
| Source and target context | The labels of the process that asked and of the object it asked for | Field by field |

## Check your understanding

1. In `system_u:object_r:httpd_sys_content_t:s0`, which field decides what the web server may do with the file, and why does the second field say `object_r`?

   <details class="deeper"><summary>Answer</summary>

   The type, `httpd_sys_content_t`: type enforcement rules are written between a process's domain and an object's type. Files normally get the generic role `object_r`, because roles matter for processes, not files (the Notebook says "generally": newer policies can set a role on other object classes too).

   </details>

2. A web page works after you copy it into the website folder, but not after you move it there. Why?

   <details class="deeper"><summary>Answer</summary>

   A copy creates a new file and inherits the folder's label. A move keeps the old inode—and the old label stored in it—from wherever the file was first written.

   </details>

3. Why should a boolean change usually be made persistent, and what happens if you make a temporary change instead?

   <details class="deeper"><summary>Answer</summary>

   A persistent change writes the new value to the policy on disk so it survives a reboot. A temporary change updates only the running system, so the boolean reverts at the next boot.

   </details>

4. A service won't start on a non-standard TCP port on a RHEL server, and the audit log shows an AVC denial for `name_bind`. What kind of SELinux fix does it need, and why?

   <details class="deeper"><summary>Answer</summary>

   It needs a **port label** (added with `semanage port -a -t <port_type> -p tcp <port>`), assigning the new port the SELinux port type that the service's domain is allowed to bind to—for example `ssh_port_t` for `sshd` or `http_port_t` for Apache. A confined domain may bind only to ports carrying an allowed port type.

   </details>

5. Why is switching SELinux to permissive mode with `setenforce` a poor fix for a denial, even though it makes the problem go away?

   <details class="deeper"><summary>Answer</summary>

   It stops enforcement for every service on the host just to work around one issue, hides the root cause, and resets at the next boot. The denial record tells you which label, boolean, or port to fix instead.

   </details>

## Where you'll see this

- `hardening-primer`: discretionary against mandatory access control.
- `hardening-mac`: AppArmor on `srv1`, the path-based system this lesson compares with.
- `hardening-ssh-server`: changing sshd's settings, which on a RHEL server can also need a port label.
- `hardening-troubleshooting`: reading refusals in the log before changing anything.

## Reference

- Peter Loscocco and Stephen Smalley, ["Integrating Flexible Support for Security Policies into the Linux Operating System"](https://www.usenix.org/legacy/publications/library/proceedings/usenix01/freenix01/full_papers/loscocco/loscocco.pdf), USENIX FREENIX 2001: mainstream systems relying on DAC, decisions on identity and ownership only, programs inheriting all of the user's permissions, coarse privileges letting one flaw give complete system access, MAC confining flawed or malicious software, NSA and Secure Computing Corporation's Flask (Abstract, section 1; where SELinux came from, Introduction)
- Pete Loscocco, ["Security-enhanced Linux available at NSA site"](https://lkml.iu.edu/hypermail/linux/kernel/0012.2/0834.html), Linux kernel mailing list, 22 December 2000: the prototype released under the GPL, confining any process including a superuser process (where SELinux came from, Introduction)
- Loscocco and Smalley, 2001 (the paper above), further sections: 1, the limits of multi-level security and the research prototypes; 2 to 2.4, policy separated from enforcement, the separate user field, labels for new files and processes, the cache and policy changes; 3.2, labels tied to inodes and set from path patterns (where SELinux came from, labels, wrong labels, reading an AVC denial)
- Ray Spencer, Stephen Smalley, Peter Loscocco, Mike Hibler, David Andersen and Jay Lepreau, ["The Flask Security Architecture: System Support for Diverse Security Policies"](https://www.usenix.org/legacy/publications/library/proceedings/sec99/full_papers/spencer/spencer.pdf), USENIX Security 1999: consulting the policy for every decision, and caching the answers (reading an AVC denial, Introduction)
- Chris Wright, Crispin Cowan, James Morris, Stephen Smalley and Greg Kroah-Hartman, ["Linux Security Modules: General Security Support for the Linux Kernel"](https://www.usenix.org/legacy/event/sec02/full_papers/wright/wright.pdf), USENIX Security 2002: why the kernel has a framework, and where it asks the module (why this one is a reading)
- James Morris, ["Have You Driven an SELinux Lately?"](https://www.kernel.org/doc/ols/2008/ols2008v2-pages-101-114.pdf), Linux Symposium 2008: Fedora Core 2 and 3, RHEL 4, the targeted policy, why booleans exist (labels, booleans, Introduction)
- [SELinux/Policies](https://fedoraproject.org/wiki/SELinux/Policies), Fedora wiki: the reasoning behind the targeted policy (seeing labels)
- LWN, ["The AppArmor debate begins"](https://lwn.net/Articles/181508/), 26 April 2006, and ["LSM stacking and the future"](https://lwn.net/Articles/804906/), 2019: paths against labels; one large module at a time (side by side, why this one is a reading)
- [Red Hat, "What is SELinux?"](https://www.redhat.com/en/topics/linux/what-is-selinux): enforcing as "the default, and recommended, mode of operation"; the targeted policy as the default policy (Introduction).
- [SELinux Notebook](https://github.com/SELinuxProject/selinux-notebook), the SELinux Project's guide; sections used:
  - [Security Context](https://github.com/SELinuxProject/selinux-notebook/blob/main/src/security_context.md): the four fields, `object_r`, the `ps -Z` example (labels on everything).
  - [Mandatory Access Control](https://github.com/SELinuxProject/selinux-notebook/blob/main/src/mac.md): subjects, objects, type enforcement, DAC checked before MAC (labels on everything).
  - [Apache SELinux Support](https://github.com/SELinuxProject/selinux-notebook/blob/main/src/apache_support.md): the `allow httpd_t etc_t:file { getattr read };` rule (labels on everything).
  - [Objects](https://github.com/SELinuxProject/selinux-notebook/blob/main/src/objects.md): labels in the `security.selinux` extended attribute, the `ls -Z` and `getfattr` examples, copying against moving (seeing labels, wrong labels).
  - [SELinux Permissive and Enforcing Modes](https://github.com/SELinuxProject/selinux-notebook/blob/main/src/modes.md): the three modes and `semanage permissive -a` (modes).
  - [Hardening SELinux](https://github.com/SELinuxProject/selinux-notebook/blob/main/src/hardening.md): the `getsebool` and `setsebool` example (booleans).
  - [Network Support](https://github.com/SELinuxProject/selinux-notebook/blob/main/src/network_support.md): `name_bind` and `name_connect`, port labels, the ephemeral range exemption (port labels).
  - [Auditing SELinux Events](https://github.com/SELinuxProject/selinux-notebook/blob/main/src/auditing.md): where AVC records go, the record's fields, the example denial (reading an AVC denial).
  - [Terminology](https://github.com/SELinuxProject/selinux-notebook/blob/main/src/terminology.md): access vector cache (reading an AVC denial).
  - [Access Vector Rules](https://github.com/SELinuxProject/selinux-notebook/blob/main/src/avc_rules.md): refusals the policy chooses not to log (reading an AVC denial).
  - [The LSM Module](https://github.com/SELinuxProject/selinux-notebook/blob/main/src/lsm_selinux.md): AppArmor as pathname-based MAC needing no labeling (side by side).
- SELinux manual pages, from the [SELinux userspace source](https://github.com/SELinuxProject/selinux):
  - [selinux(8)](https://github.com/SELinuxProject/selinux/blob/main/libselinux/man/man8/selinux.8): modes in `/etc/selinux/config`, the deprecated `disabled` and `selinux=0`, the targeted policy, `/.autorelabel`, `file_t` (labels, modes).
  - [getenforce(8)](https://github.com/SELinuxProject/selinux/blob/main/libselinux/man/man8/getenforce.8) and [setenforce(8)](https://github.com/SELinuxProject/selinux/blob/main/libselinux/man/man8/setenforce.8): reading and switching the running mode (modes).
  - [sestatus(8)](https://github.com/SELinuxProject/selinux/blob/main/policycoreutils/sestatus/sestatus.8): the example output (modes).
  - [restorecon(8)](https://github.com/SELinuxProject/selinux/blob/main/policycoreutils/setfiles/restorecon.8): labels from the policy, type only unless `-F`, `-R`, `-v`, `-n` (wrong labels).
  - [semanage-fcontext(8)](https://github.com/SELinuxProject/selinux/blob/main/python/semanage/semanage-fcontext.8): the `/web` example and running `restorecon` afterwards (wrong labels).
  - [selabel_file(5)](https://github.com/SELinuxProject/selinux/blob/main/libselinux/man/man5/selabel_file.5): a file-context pattern must match the whole path (wrong labels).
  - [semanage-boolean(8)](https://github.com/SELinuxProject/selinux/blob/main/python/semanage/semanage-boolean.8), [getsebool(8)](https://github.com/SELinuxProject/selinux/blob/main/libselinux/man/man8/getsebool.8) and [setsebool(8)](https://github.com/SELinuxProject/selinux/blob/main/policycoreutils/setsebool/setsebool.8): booleans as if-then-else rules, `httpd_can_sendmail`, `-l -C`, `-P` (booleans).
  - [semanage-port(8)](https://github.com/SELinuxProject/selinux/blob/main/python/semanage/semanage-port.8): the `http_port_t` and `ssh_port_t` examples (port labels).
  - [audit2allow(1)](https://github.com/SELinuxProject/selinux/blob/main/python/audit2allow/audit2allow.1): `audit2why` as `audit2allow -w`, and the warning about broad rules (from a denial to a fix).
- [ausearch(8)](https://man7.org/linux/man-pages/man8/ausearch.8.html): `-m` by record type, `-ts recent` (reading an AVC denial).
- [sealert(8), openSUSE manual pages](https://manpages.opensuse.org/Tumbleweed/setroubleshoot-server/sealert.8.en.html): `sealert -a` scanning a log file and writing alerts to standard output (from a denial to a fix).
- [ls(1)](https://man7.org/linux/man-pages/man1/ls.1.html), [ps(1)](https://man7.org/linux/man-pages/man1/ps.1.html), [id(1)](https://man7.org/linux/man-pages/man1/id.1.html) and [chcon(1)](https://man7.org/linux/man-pages/man1/chcon.1.html): the `-Z` options and setting a label by hand (seeing labels, wrong labels).
- [Docker documentation, AppArmor security profiles for Docker](https://docs.docker.com/engine/security/apparmor/): the `docker-default` profile for containers (why this one is a reading).
- [Linux kernel documentation, AppArmor](https://docs.kernel.org/admin-guide/LSM/apparmor.html): task profiles, unconfined tasks without one (side by side).
- [apparmor.d(5)](https://manpages.debian.org/trixie/apparmor/apparmor.d.5.en.html): profiles for given programs, path rules (side by side).
- [Debian wiki, AppArmor/HowToUse](https://wiki.debian.org/AppArmor/HowToUse): AppArmor on by default since Debian 10, complain and enforce modes (side by side).
- [Red Hat EX200 RHCSA exam objectives](https://www.redhat.com/en/services/training/ex200-red-hat-certified-system-administrator-rhcsa-exam): the SELinux items this lesson covers.
- The PYITE virtual machine's `/sys/kernel/security/lsm`, and `id -Z` and `ps -Z` in the `pyite/linux` image, measured on 15 December 2026: AppArmor active, SELinux not (why this one is a reading).
