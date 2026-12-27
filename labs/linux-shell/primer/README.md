# Linux, the shell and the file tree

When you type a command on a Linux server, it feels like you are talking straight to the machine.
In reality, several separate pieces sit between your keyboard and the disk. If a command fails with
"file not found", removes the wrong files, or ignores Ctrl-C, you need to know which piece did what.

Here is the plain picture. Your **terminal** reads your keys and draws characters on screen. The
**shell** reads each line, rewrites shortcuts like `*.log`, and asks the **kernel** to start a
program. The kernel owns the hardware and treats almost everything—files, directories, devices, and
even pipes between programs—as one tree starting at `/`.

In `basics-linux` you used a terminal to run network tools and wrote a small loop. That was enough
to run the network labs. This module starts again at the first command, in `shell-first-steps`, and
takes you to the level a server administrator uses every day. You will see how the shell rewrites a
line, what a file really is, where system files live, and how to find and filter text at scale. This
lesson has nothing to run. It gives you the mental map that the labs then show live, most of them on
`srv1`, a Debian server, and `ws1`, a workstation next to it.

Here is where the module sits. Each box is a series of short labs or a reading lesson like this one.

```mermaid
flowchart TD
  B["basics-linux<br/>(basics, done)"] --> P["shell-primer<br/>(this lesson)"]
  P --> S["shell-first-steps<br/>first commands, pipes, processes"]
  S --> R["shell-reading-how-commands-run<br/>(reading)"]
  R --> F["shell-files<br/>the tree, names, links"]
  F --> T["shell-text<br/>streams, grep, filters"]
  T --> E["shell-environment<br/>help, variables, archives"]
  E --> K["shell-reading-backups<br/>(reading)"]
  K --> X["shell-troubleshooting"]
  X --> U["linux-users, then<br/>linux-systemd"]
```

## The kernel and everything else

If every program could write straight to a disk or grab a network card, one bug would corrupt
another program's data. Linux avoids that by splitting the system into two layers, much like a
restaurant.

The **kernel** is the kitchen: only the cooks touch the stoves and knives. The ordinary programs
you run are the waiters. A waiter cannot cook, but can pass an order through the hatch and carry
back what comes out. A waiter who asks for something not on the menu, or for another table's food,
gets told no.

Strictly speaking, "Linux" names just that first layer, the kernel. Its own documentation calls it
"a clone of the operating system Unix, written from scratch by Linus Torvalds" with help from many
others. The kernel owns the hardware. It decides which program gets the processor next, hands out
memory, keeps the file systems, and drives the network cards. It also refuses anything a program
is not allowed to do.

No ordinary program touches a disk or a network card itself; it asks the kernel. Those requests are
**system calls**. The Linux manual calls them "the fundamental interface between an application and
the Linux kernel".

Everything outside the kernel is the **userland** (or user space): the ordinary programs the kernel
runs. Your shell is one of them. Basic tools such as `ls`, `cp` and `mkdir` come from GNU's Not
Unix (GNU) coreutils, a separate project, and bash itself is GNU's shell.

```play
zoom: next
say: >-
  If every program could write straight to a disk, or grab a network card, one bug could wreck another
  program's data. So Linux splits the system into two layers, a bit like a restaurant. The kernel is the
  kitchen: only the cooks touch the stoves and knives. The programs you run are the waiters. A waiter can't
  cook, but can pass an order through the hatch, and carry back what comes out. And a waiter who asks for
  something not on the menu, or for another table's food, is told no.
mark: [(none), ["userland: the waiters", "kernel: the kitchen"], "kernel: the kitchen", "userland: the waiters", "system calls: the hatch", "kernel: the kitchen"]
```

```mermaid
flowchart LR
  subgraph US["userland: the waiters"]
    direction TB
    bash["bash, your shell"]
    tools["ls, cp, mkdir"]
    sd["systemd, process 1"]
  end
  US -->|"system calls: the hatch"| K["kernel: the kitchen"]
  K --> HW["processor, memory, disks, network cards"]
```

```play
zoom: same
say: >-
  Strictly speaking, Linux is the name of just that first layer, the kernel. Its own documentation calls it
  a clone of the Unix operating system, written from scratch. The kernel owns the hardware. It decides which
  program gets the processor next, hands out memory, keeps the file systems, and drives the network cards.
  It also refuses anything a program isn't allowed to do. No ordinary program touches a disk or a network
  card itself: it asks the kernel, and those requests are called system calls. The Linux manual calls them
  the fundamental interface between an application and the Linux kernel.
mark: ["kernel: the kitchen", ~, "processor, memory, disks, network cards", ~, "kernel: the kitchen", "system calls: the hatch", ~]
```

A running program is called a **process**, and each one gets a number. Process 1, the first program
the kernel starts at boot, is **systemd** on Debian (its default since Debian 8) and on Red Hat
Enterprise Linux alike. It describes itself as "a system and service manager". As process 1, it
brings up and looks after every other service. The `linux-systemd` module is all about it.

```play
zoom: same
say: >-
  Everything outside the kernel is the userland, or user space: the ordinary programs the kernel runs. Your
  shell is one of them. Basic tools such as ls, cp and mkdir come from GNU coreutils, a separate project, and
  bash itself is GNU's shell. A running program is called a process, and each one gets a number. Process 1,
  the first program the kernel starts at boot, is systemd on Debian, its default since Debian 8, and on Red
  Hat Enterprise Linux alike. It calls itself a system and service manager: as process 1, it brings up and
  looks after every other service. The linux-systemd module is all about it.
mark: ["userland: the waiters", "bash, your shell", "ls, cp, mkdir", "userland: the waiters", "systemd, process 1", ~, ~]
```

### Two halves that met in 1991

The split between kernel and userland is also how Linux began. By the early 1990s, the GNU Project
had put together a whole free Unix-like system apart from the kernel: its shell, its C compiler and
its tools were done. But its own kernel, the Hurd, was far from ready.

On 25 August 1991, Linus Torvalds posted to comp.os.minix, a Usenet newsgroup, that he was writing a
free operating system for 386 and 486 PCs: "just a hobby, won't be big and professional like gnu".
It had been brewing since April. What he had written was the kernel. For everything else he had
ported GNU's programs, bash and the GNU C compiler (gcc), and reported that things seemed to work.
From the first post, **Torvalds wrote the kernel and ran the existing free userland on top of it,
rather than writing a whole system**. In 1992 Linux became free software, and the GNU Project's own
account says it filled the last major gap in the GNU system. That is why "Linux" strictly names the
kernel, and why the bash you type into is GNU's.

```play
show: next
say: >-
  The split between the kernel and the userland is also how Linux began. By the early 1990s, the GNU Project
  had put together a whole free system apart from the kernel: its shell, its C compiler and its tools were
  done. But its own kernel, the Hurd, was far from ready. Then, on the 25th of August 1991, Linus Torvalds
  posted to a Usenet newsgroup that he was writing a free operating system for 386 and 486 PCs. He called it
  just a hobby, brewing since April. What he had written was the kernel. For everything else, he had ported
  GNU's own programs, bash and the GNU C compiler, and he reported that things seemed to work. So the two
  halves met: a kernel from Torvalds, and a userland from GNU. In 1992 Linux became free software, and the
  GNU Project's own account says it filled the last major gap in the GNU system. That's why, strictly
  speaking, Linux names just the kernel, and why the bash you type into is GNU's.
card: [0, 1, ~, 2, ~, ~, 3, ~, 4, ~]
mark: [(none), ["GNU: shell, gcc, tools", done], ["the Hurd (GNU kernel)", far from ready], 386 and 486 PCs, ["Linux kernel (Torvalds)", a hobby since April], Linux kernel (Torvalds), seems to work, ["GNU: shell, gcc, tools", "Linux kernel (Torvalds)"], free in 1992, ["Linux kernel (Torvalds)", "ported to Linux: bash, gcc"]]
```

```show
title: "A kernel without a system, a system without a kernel"
text: "Step through the two halves of a free Unix-like system in 1991, and how they met."
simplifies: "Two rows stand for the whole GNU system and Torvalds' first kernel; the versions he ported (bash 1.08, gcc 1.40) and the Minix world he posted to are left out."
stage:
  nodes:
    gnu: {at: [40, 130], kind: server, label: "GNU: shell, gcc, tools"}
    hurd: {at: [280, 30], kind: server, label: the Hurd (GNU kernel)}
    linux: {at: [280, 230], kind: server, label: Linux kernel (Torvalds)}
    pc: {at: [520, 230], kind: host, label: 386 and 486 PCs}
  links: [gnu-hurd, gnu-linux, linux-pc]
start:
  links: {gnu:linux: down, linux:pc: down}
tables:
  "a free Unix-like system, 1991":
    columns: [piece, written by, state]
    rows: []
simulate:
  - caption: "Early 1990s: the GNU Project has its shell, C compiler and tools done, but its own kernel, the Hurd, is far from ready (GNU Project, Linux and the GNU System)."
    ports: {gnu:hurd: {text: done, tone: ok}, hurd:gnu: {text: far from ready, tone: bad}}
    tables: {"a free Unix-like system, 1991": {set: [["shell, C compiler, tools", GNU Project, done], ["kernel (the Hurd)", GNU Project, far from ready]]}}
  - caption: "25 August 1991: Linus Torvalds posts to comp.os.minix that he is writing a free operating system for 386 and 486 PCs, just a hobby, brewing since April."
    links: {linux:pc: up}
    ports: {linux:pc: {text: a hobby, tone: info}}
    tables: {"a free Unix-like system, 1991": {set: [[Linux kernel, Linus Torvalds, a hobby since April]]}}
  - caption: "What he wrote is the kernel. On top of it he runs GNU's programs: he has ported bash and gcc, and things seem to work."
    links: {gnu:linux: up}
    send: [{from: gnu, to: linux, label: "bash, gcc ported", color: "#2b8a3e"}]
    ports: {gnu:linux: {text: seems to work, tone: ok}}
    tables: {"a free Unix-like system, 1991": {set: [["shell, C compiler, tools", GNU Project, "ported to Linux: bash, gcc"]]}}
  - caption: "In the end, Linux became free software in 1992 and filled GNU's last major gap: Torvalds' kernel under GNU's userland, as on srv1 today."
    ports: {linux:pc: {text: free in 1992, tone: ok}}
    tables: {"a free Unix-like system, 1991": {set: [[Linux kernel, Linus Torvalds, free software in 1992]]}}
```

```play
show: next
say: >-
  Watch the whole chain at work when you type ls /etc and press Enter. The terminal hands your keystrokes to
  the kernel, which passes them on to bash, the program reading the terminal. bash finds a program file
  called ls in the folders listed in PATH: /usr/bin/ls. It asks the kernel to start it as a new process,
  with the argument /etc, and then it waits. Now, ls can't read the disk itself. It asks the kernel for the
  entries of the directory /etc, and the kernel reads them from the file system. ls sorts the names and
  writes them to its output. Its output is the terminal, so the kernel carries the text there, and the
  terminal draws it. Then ls exits with status zero, which means success. The kernel tells bash, which stops
  waiting and prints the next prompt. Every arrow into the kernel was a system call: even one small command
  is a conversation with the kernel.
card: [0, 1, 2, ~, 3, ~, 4, ~, 5, ~, ~]
mark: ["term · terminal", pass my keystrokes on, start /usr/bin/ls /etc, waiting, "disk · disk", list the entries of /etc, write this text to my output, "term · terminal", "(told: ls has finished)", "bash · bash", "kernel · kernel"]
```

```show
title: What happens when you run ls /etc
text: Step through who asks whom. The arrows into the kernel are system calls.
simplifies: The terminal's link to bash really runs through a pseudoterminal inside the kernel (next section); the many small system calls ls makes are shown as one request each.
stage:
  nodes:
    term: {at: [60, 60], icon: "🖥", label: terminal}
    bash: {at: [300, 60], icon: "🐚", label: bash}
    ls: {at: [540, 60], icon: "⚙", label: ls process}
    kernel: {at: [300, 230], icon: "🧠", label: kernel}
    disk: {at: [540, 230], icon: "💽", label: disk}
  links:
    - term-kernel
    - bash-kernel
    - ls-kernel
    - kernel-disk
tables:
  "who did what":
    columns: [step, program, asked the kernel to]
    rows: []
simulate:
  - caption: You type ls /etc and press Enter. The terminal hands the keystrokes to the kernel, which passes them to bash, the program reading the terminal.
    send: [{path: [term, kernel, bash], label: "ls /etc ⏎", color: "#e8590c"}]
    tables: {"who did what": {set: [[1, terminal, "pass my keystrokes on"]]}}
  - caption: bash finds a program file called ls in the folders of PATH, /usr/bin/ls, and asks the kernel to start it as a new process with the argument /etc. Then it waits.
    send: [{from: bash, to: kernel, label: "start /usr/bin/ls", color: "#1c7ed6"}]
    tables: {"who did what": {set: [[2, bash, "start /usr/bin/ls /etc"]]}}
    ports: {bash:kernel: {text: waiting, tone: muted}}
  - caption: ls can't read the disk itself. It asks the kernel for the entries of the directory /etc, and the kernel reads them from the file system.
    send:
      - {from: ls, to: kernel, label: "read dir /etc", color: "#1c7ed6"}
      - {from: kernel, to: disk, label: read, color: "#1c7ed6", at: 0.6}
    tables: {"who did what": {set: [[3, ls, "list the entries of /etc"]]}}
  - caption: ls sorts the names and writes them to its output. Its output is the terminal, so the kernel carries the text there and the terminal draws it.
    send: [{path: [ls, kernel, term], label: "names…", color: "#c2255c"}]
    tables: {"who did what": {set: [[4, ls, "write this text to my output"]]}}
  - caption: ls exits with status 0, success. The kernel tells bash, which stops waiting and prints the next prompt.
    send: [{from: kernel, to: bash, label: "ls exited: 0", color: "#2b8a3e"}]
    ports: {bash:kernel: null}
    tables: {"who did what": {set: [[5, bash, "(told: ls has finished)"]]}}
```

```play
show: What happens when you run ls /etc
think: 4
wait: 1
say: >-
  So, a program wants to read a file on the disk. What does it do?
card: [{still: 3}]
mark: [(none)]
```

```play
show: What happens when you run ls /etc
say: >-
  It asks the kernel, with a system call, and the kernel reads the disk and checks that the program is
  allowed to. Only the kernel drives the hardware and checks permissions. Root may ask for more, but root
  still asks: every program, root's included, goes through system calls. And the shell has no part in it:
  it started the program, and that's all.
card: [{still: 3}]
mark: [["kernel · kernel", list the entries of /etc], "kernel · kernel", ~, ["bash · bash", start /usr/bin/ls /etc]]
```

```quiz
question: "A program wants to read a file on the disk. What does it do?"
choices:
  - text: "It asks the kernel with a system call, and the kernel reads the disk and checks it's allowed"
    correct: true
    why: "Only the kernel drives the hardware and checks permissions. Every program, root's included, goes through system calls."
  - text: "It reads the disk's blocks itself, if it's running as root"
    why: "Root may ask for more, but still asks: the request is a system call either way."
  - text: "It asks the shell to read it"
    why: "The shell is an ordinary program too. It started the program, but has no part in its file reads."
```

## Distributions: one kernel, different choices

A kernel alone is not a system you can log in to. A **distribution** packs the Linux kernel with a
userland—the shell, GNU tools, systemd, libraries, and servers. It also chooses how you install
software, which security module restricts what each program can access, and how often new versions
ship.

Instead of downloading installers by hand, Linux distributions use a **package manager**. It fetches
software from trusted **repositories** (online catalogs) and automatically installs any
**dependencies** (other packages a program needs). This lesson compares two distribution families,
the two whose package tools the Linux Professional Institute's LPIC-1 certification covers (last
section), and these labs use the first.

```play
zoom: next
say: >-
  A kernel alone isn't a system you can log in to. A distribution packs the Linux kernel together with a
  userland: the shell, the GNU tools, systemd, libraries and servers. It also chooses how you install
  software, which security module restricts what each program can access, and how often new versions ship.
  Instead of downloading installers by hand, a Linux distribution uses a package manager. It fetches
  software from trusted repositories, which are online catalogs, and installs any dependencies, the other
  packages a program needs, automatically. This lesson compares two families of distributions, the two whose
  package tools the Linux Professional Institute's LPIC-1 certification covers, and these labs use the first.
mark: [(none), (none), [Package manager, Releases, Security module], Package manager, ~, ["Debian, Ubuntu", "Red Hat Enterprise Linux (RHEL), CentOS Stream, Fedora"]]
```

| | Debian, Ubuntu | Red Hat Enterprise Linux (RHEL), CentOS Stream, Fedora |
|---|---|---|
| Package file | `.deb` | RPM Package Manager (RPM) package (`.rpm`) |
| Low-level tool | `dpkg` unpacks and installs one package | `rpm` |
| Package manager | Advanced Package Tool (APT, run as `apt`): fetches from repositories, resolves dependencies | `dnf`: fetches from repositories, resolves dependencies on RPM systems |
| Releases | Debian stable: "typically over 1 year between releases", five years of life (three of full support, two of Long Term Support (LTS)). Ubuntu: a release every six months, and an LTS every two years with five years of security maintenance | RHEL: a ten-year life cycle per major version. Fedora feeds CentOS Stream, and CentOS Stream becomes the next RHEL minor release |
| Security module | AppArmor on Ubuntu ("installed and loaded by default") | Security-Enhanced Linux (SELinux); the Red Hat Certified System Administrator (RHCSA) exam asks you to set its enforcing and permissive modes |

```play
zoom: prev
say: >-
  On Debian and Ubuntu, a package is a .deb file. On the Red Hat side, it's an RPM package, a .rpm file.
  The low-level tool, dpkg, unpacks and installs one package, and rpm does the same on Red Hat systems.
  Above them sits the package manager: APT, run as apt, on Debian, and dnf on RPM systems. Both fetch from
  the repositories and resolve the dependencies for you. Releases differ too. Debian stable typically
  comes out more than a year apart, with five years of life: three of full support, then two of long term
  support. Ubuntu ships a release every six months, and a long term support release every two years, with
  five years of security maintenance. RHEL gives each major version a ten-year life cycle. And each family
  switches on a different security module: AppArmor, installed and loaded by default on Ubuntu, and SELinux
  on Red Hat. The Red Hat administrator exam, the RHCSA, asks you to set SELinux's enforcing and permissive
  modes.
mark: [Package file, ~, Low-level tool, Package manager, ~, Releases, ~, ~, ~, Security module, ~]
```

```play
zoom: same
say: >-
  So, say you learn grep, sed and the file tree on Debian. What changes when you log in to a RHEL server?
mark: ["(none)"]
```

What does **not** differ is just as important. Both families run the Linux kernel, the same bash,
the same GNU coreutils, `grep` and `sed`, the same systemd, and the same file tree. That is why the
shell skills in this module carry over: `grep -c error /var/log/...` works the same on Debian and
RHEL (`grep` searches a file for lines matching `error`, and `-c` counts those lines instead of
printing them; you run `grep -c` in `shell-text-regex`). What changes is mostly the package tool,
some package and config file names, and which security module is switched on.

```mermaid
flowchart LR
  D["Debian, Ubuntu"] --> SAME["the same: the Linux kernel, bash, GNU coreutils, grep and sed, systemd, the file tree"]
  R["RHEL, CentOS Stream, Fedora"] --> SAME
  D --> DIFF["different: the package tool, some package and config file names, the security module"]
  R --> DIFF
```

```play
zoom: prev
say: >-
  Less than you might think, and what doesn't differ is just as important. Both families run the Linux
  kernel, the same bash, the same GNU coreutils, grep and sed, the same systemd, and the same file tree.
  That's why the shell skills in this module carry over. `grep -c error` on a log file works the same on
  Debian and on RHEL: grep searches the file for lines that match error, and dash c counts those lines
  instead of printing them. What changes is mostly the package tool, some package and config file names,
  and which security module is switched on.
mark: [(none), "the same: the Linux kernel, bash, GNU coreutils, grep and sed, systemd, the file tree", ~, ~, "different: the package tool, some package and config file names, the security module"]
```

<details class="deeper"><summary>Going deeper: how a Debian release is made</summary>

Debian keeps three distributions at once. New packages arrive in **unstable** (always called
*sid*), where developers work. After "some degree of testing in unstable", a package moves into
**testing** once it installs cleanly and has fewer release-critical bugs than the unstable version.

Before a release, testing is **frozen**: only fixes for release-critical bugs may still come in.
When the bug count is low enough, the frozen testing "is declared stable and released with a
version number". The current stable is Debian 13, *trixie*, which is what `srv1` runs.

</details>

```play
show: next
say: >-
  How is a release made? The two families do it differently. Debian keeps three distributions at once. A
  developer uploads a new version of a package, and it lands in unstable, always called sid, where the
  developers work. After some testing in unstable, the package moves into testing, once it installs cleanly
  and has fewer release-critical bugs than the version in unstable. Before a release, testing is frozen:
  only fixes for release-critical bugs may still come in. When the bug count is low enough, the frozen
  testing is declared stable, and released with a version number. The current stable is Debian 13, trixie,
  and that's what srv1 runs. On the Red Hat side, Fedora is the upstream project that future RHEL major
  releases are based on. Red Hat develops RHEL's source code in public, in CentOS Stream, and Stream's code
  becomes the next RHEL minor release.
card: [0, ~, ~, 1, 2, ~, 3, ~, 4, 5]
mark: [(none), ~, ["sid · unstable (sid)", "testing · testing", "stable · stable (13)"], ["sid · unstable (sid)", new version], "testing · testing", frozen later, "stable · stable (13)", ~, "fedora · Fedora", ["stream · CentOS Stream", "rhel · RHEL"]]
```

```show
title: Two ways a release is made
text: Debian moves packages through three distributions; Red Hat develops RHEL in public in CentOS Stream.
simplifies: Each family is reduced to three boxes; freezes, point releases and oldstable are not shown.
stage:
  nodes:
    sid: {at: [60, 60], icon: "🧪", label: unstable (sid)}
    testing: {at: [300, 60], icon: "🔍", label: testing}
    stable: {at: [540, 60], icon: "🏠", label: stable (13)}
    fedora: {at: [60, 230], icon: "🧪", label: Fedora}
    stream: {at: [300, 230], icon: "🔍", label: CentOS Stream}
    rhel: {at: [540, 230], icon: "🏢", label: RHEL}
  links: [sid-testing, testing-stable, fedora-stream, stream-rhel]
simulate:
  - caption: A Debian developer uploads a new version of a package. It lands in unstable, where active development happens.
    ports: {sid:testing: {text: new version, tone: info}}
  - caption: Once it has been tested in unstable, installs cleanly and has fewer release-critical bugs, it moves into testing.
    send: [{from: sid, to: testing, label: "package 1.2", color: "#2b8a3e"}]
    ports: {sid:testing: null, testing:stable: {text: frozen later, tone: warn}}
  - caption: At release time testing is frozen, then declared the new stable. Servers run stable.
    send: [{from: testing, to: stable, label: release, color: "#2b8a3e"}]
    ports: {testing:stable: null}
  - caption: On the Red Hat side, Fedora is the upstream project future RHEL major releases are based on.
    send: [{from: fedora, to: stream, label: "next major's base", color: "#1c7ed6"}]
  - caption: Red Hat develops RHEL's source code in CentOS Stream, and Stream's code becomes the next RHEL minor release.
    send: [{from: stream, to: rhel, label: "next minor", color: "#2b8a3e"}]
```

```quiz
question: "You learn grep, sed and the file tree on Debian. What changes when you log in to a RHEL server?"
choices:
  - text: "Mostly the package tools (dnf and rpm instead of apt and dpkg), some package names and the security module"
    correct: true
    why: "Both families use the same kernel, bash, GNU tools, systemd and file tree; packaging and defaults are where they differ."
  - text: "Everything: RHEL runs a different kernel and a different shell"
    why: "Both run the Linux kernel and bash; the shell commands of this module work on both."
  - text: "Nothing at all"
    why: "Installing software is different: .rpm packages and dnf on RHEL, .deb packages and apt on Debian."
```

## The terminal, the shell, and the programs it starts

When you run `ping` and press Ctrl-C to stop it, `ping` exits while your shell stays open. That
works because three separate things meet every time you type, and their names are easy to mix up.

* The **terminal** draws characters and reads your keys. Once it was a physical device on a serial
  cable; today it is a program, such as a terminal window, the PYITE console, or a remote Secure
  Shell (SSH) session (`ssh`). It has no idea what a command is.
* The **shell** (bash on `srv1`) reads lines from the terminal, works out what you meant, starts
  programs, and waits for them. It is just an ordinary program connected to the terminal.
* The **programs** the shell starts (`ls`, `grep`, `ping`) share that same terminal. While one runs
  in the foreground, your keystrokes go to it, not to the shell.

```play
zoom: next
say: >-
  When you run ping and press Ctrl-C to stop it, ping exits, but your shell stays open. That works because
  three separate things meet every time you type, and their names are easy to mix up. The terminal draws
  characters and reads your keys. Once it was a physical device on a serial cable. Today it's a program: a
  terminal window, the PYITE console, or a remote Secure Shell session, ssh. It has no idea what a command
  is. The shell, bash on srv1, reads lines from the terminal, works out what you meant, starts programs,
  and waits for them. It's just an ordinary program connected to the terminal. The programs the shell
  starts, like ls, grep and ping, share that same terminal. While one runs in the foreground, your
  keystrokes go to it, not to the shell.
mark: [(none), [the terminal, the shell, the programs], [the terminal, draws characters and reads your keys], ~, ~, ~, [the shell, "bash: reads a line, works out what you meant, waits"], ~, [the programs, "ls, grep, ping: share the same terminal"], ~]
```

```mermaid
flowchart LR
  subgraph T["the terminal"]
    T1["draws characters and reads your keys"]
  end
  subgraph S["the shell"]
    S1["bash: reads a line, works out what you meant, waits"]
  end
  subgraph P["the programs"]
    P1["ls, grep, ping: share the same terminal"]
  end
  T1 -->|"the pseudoterminal, in the kernel"| S1
  S1 -->|"starts"| P1
```


Between the terminal program and bash sits a **pseudoterminal** inside the kernel. It is a pair of
virtual devices: whatever the terminal writes into one end arrives at the other "as though it was
input typed on a terminal".

```play
zoom: same
say: >-
  Between the terminal program and bash sits a pseudoterminal, inside the kernel. It's a pair of virtual
  devices: whatever the terminal writes into one end arrives at the other, as though it was input typed on
  a terminal.
mark: ["the pseudoterminal, in the kernel", ~]
```

The kernel's terminal driver also watches for special keys. The one you use most is **Ctrl-C**. It
is not sent to the running program as text. Instead, the kernel turns it into an interrupt
**signal** (`SIGINT`), a short message telling a process to stop.

The kernel delivers `SIGINT` only to the terminal's **foreground process group**, which is the
program you are running right now. An interactive bash puts each command it starts into a process
group of its own, so bash itself is not hit.

```play
show: next
say: >-
  The kernel's terminal driver also watches for special keys, and the one you use most is Ctrl-C. Watch who
  does what when you press it. You type ping 192.168.2.10 on h1, and press Enter. The keys go through the
  kernel's terminal driver, the tty, to bash, which is in the foreground. bash starts ping as a new process,
  in a group of processes of its own, called a process group. It makes that group the terminal's
  foreground, and waits. ping writes a line for each reply to the terminal it inherited from bash. Three
  replies come back, one a second. Now you press Ctrl-C. It isn't sent to ping as text. The terminal writes
  the interrupt character, and the kernel's terminal driver turns it into an interrupt signal, SIGINT: a
  short message telling a process to stop. The kernel delivers it only to the group in front, the
  foreground process group: the program you're running right now. So only ping gets it, and bash isn't
  signaled. ping catches the interrupt, prints its summary, three packets transmitted, three received, and
  exits. bash never got the signal. It takes the foreground back, and prints a new prompt. That's because
  an interactive bash puts each command it starts into a process group of its own, so bash itself isn't
  hit.
card: [0, ~, 1, ~, 2, ~, 3, ~, 4, ~, ~, ~, ~, 5, ~, 6, ~]
mark: [(none), ~, "ping 192.168.2.10 ⏎", the line, "start, in its own process group", [waiting, foreground], "64 bytes … icmp_seq=1 ttl=63", 3 reply lines, Ctrl-C, ~, interrupt signal (SIGINT), ~, not signaled, "3 packets transmitted, 3 received", "exited, status 0", "h1:/#", (none)]
```

```show
title: Who stops ping when you press Ctrl-C
text: The terminal, the kernel's terminal driver, bash and ping each play a part. The ping lines are from a real run on h1 in shell-first-steps-commands.
simplifies: "The pseudoterminal's two ends are one party; ping's packets on the network are left out. In the run, timeout sent the SIGINT that Ctrl-C would; ping's summary is its own."
scene:
  type: ladder
  from: "shell-first-steps-commands, ping 192.168.2.10 on h1, stopped by SIGINT after 3 replies"
  parties: [{term: terminal}, {tty: terminal driver}, {bash: bash}, {ping: ping}]
simulate:
  - caption: You type ping 192.168.2.10 and press Enter. The keys go through the kernel's terminal driver (tty) to bash, which is in the foreground.
    send: [{from: term, to: tty, label: "ping 192.168.2.10 ⏎"}, {from: tty, to: bash, label: "the line", at: 0.6}]
  - caption: bash starts ping as a new process in a group of processes of its own (a process group), makes that group the terminal's foreground, and waits.
    send: [{from: bash, to: ping, label: "start, in its own process group"}]
    mark: {bash: {text: waiting, tone: muted}, ping: {text: foreground, tone: info}}
  - caption: ping writes a line per reply to the terminal it inherited from bash. Three replies come back, one a second.
    send: [{from: ping, to: tty, label: "64 bytes … icmp_seq=1 ttl=63"}, {from: tty, to: term, label: "3 reply lines", at: 0.6}]
  - caption: You press Ctrl-C. The terminal writes the interrupt character, and the terminal driver turns it into the interrupt signal, SIGINT, for the group in front (the foreground group). Only ping gets it; bash is not in that group.
    send: [{from: term, to: tty, label: "Ctrl-C"}, {from: tty, to: ping, label: "interrupt signal (SIGINT)", at: 0.6}]
    mark: {bash: {text: not signaled, tone: muted}}
  - caption: "ping catches the interrupt, prints its summary and exits: 3 packets transmitted, 3 received, 0% packet loss."
    send: [{from: ping, to: tty, label: "3 packets transmitted, 3 received"}, {from: tty, to: term, label: summary, at: 0.6}, {from: ping, to: bash, label: "exited, status 0", at: 1.2}]
    mark: {ping: {text: exited, tone: muted}}
  - caption: bash, which never got the signal, takes the foreground back and prints a new prompt.
    send: [{from: bash, to: tty, label: "prompt"}, {from: tty, to: term, label: "h1:/#", at: 0.6}]
    mark: {bash: {text: foreground, tone: ok}, ping: null}
```

```quiz
question: "Why doesn't Ctrl-C close your shell when it stops a running ping?"
choices:
  - text: "The kernel sends SIGINT only to the terminal's foreground process group, and bash put ping in a group of its own"
    correct: true
    why: "That's job control: the foreground group gets keyboard signals; bash, waiting in the background, doesn't."
  - text: "bash reads the Ctrl-C and kills ping on your behalf"
    why: "The kernel's terminal driver makes the signal; bash isn't asked."
  - text: "The terminal window sends a kill command to ping by its process number"
    why: "The terminal only writes the interrupt character. It doesn't know which processes exist."
```

## How bash reads a line

The most useful thing to know about the shell is that **the command never sees what you typed**.
bash rewrites the line first, and the program receives only the result. When `rm *.log` removes
twelve files, `rm` never saw a star. bash replaced `*.log` with twelve file names before `rm` even
started. Most shell surprises come from one of those rewriting steps happening when you did not
expect it.

```play
zoom: next
say: >-
  The most useful thing to know about the shell is that the command never sees what you typed. bash
  rewrites the line first, and the program gets only the result. When `rm *.log` removes twelve files, rm
  never saw a star. bash replaced star dot log with twelve file names before rm even started. Most shell
  surprises come from one of those rewriting steps happening when you didn't expect it. The bash manual
  lists the steps, and their order matters.
mark: [(none), ~, ~, ~, ~, read the line]
```

The bash manual lists the steps, and their order matters:

1. **Read and split the line into words and operators.** Spaces separate words, unless they are
   quoted. Operators such as `|`, `>`, `;` and `&` end a word even without spaces.
2. **Set aside** redirections (such as `> file`, which sends output to a file instead of the
   terminal) and any temporary variable assignments placed in front of the command.
3. **Expand** each remaining word, strictly in this order:
   - brace expansion (`{a,b}`, generating one word per item in the list);
   - left to right: tilde (`~`, your home directory), parameter and variable (`$WORD`, the value
     stored in a variable), arithmetic (`$((...))`, a math calculation), and command substitution
     (`$(...)`, the output of another command);
   - word splitting (cutting unquoted expansion results at spaces);
   - pathname expansion, also called **globbing** (matching patterns such as `*.log` against real
     files);
   - quote removal last of all.
4. **Perform the redirections**, so the command's input and output go where you asked.
5. **Find the command**: a shell function, a built-in command, or a program file in one of the
   folders listed in the `PATH` variable (the list of directories bash searches for programs).
6. **Run it** with the expanded words as its arguments, and wait for its exit status.

```mermaid
flowchart TD
  subgraph S1["step 1: read and split"]
    direction LR
    A["read the line"] --> B["split into words and operators"]
  end
  subgraph S2["step 3: expand, in order"]
    direction LR
    C["brace expansion {a,b}"] --> D["tilde, $variables, $((math)), $(commands)"]
    D --> E["word splitting (unquoted results only)"]
    E --> F["pathname expansion *, ?, [...]"]
    F --> G["quote removal"]
  end
  subgraph S3["4 to 6: redirect, find, run"]
    direction LR
    H["redirections"] --> I["find the command and run it"]
  end
  S1 --> S2 --> S3
```

```play
zoom: prev
say: >-
  First, bash reads the line, and splits it into words and operators. Spaces separate words, unless they're
  quoted. Operators such as the pipe, the greater-than sign, the semicolon and the ampersand end a word, even
  without spaces. Second, it sets aside the redirections, such as greater-than file, which sends output to
  a file instead of the terminal, along with any temporary variable assignments in front of the command.
  Third, it expands each remaining word, strictly in this order. Brace expansion makes one word for each
  item in a list. Then, left to right: the tilde, your home directory; variables, the value stored in a
  variable; arithmetic, a math calculation; and command substitution, the output of another command. Then
  word splitting cuts the unquoted results of those expansions at spaces. Pathname expansion, also called
  globbing, matches patterns such as star dot log against real files. And quote removal comes last of
  all. Fourth, bash performs the redirections, so the command's input and output go where you asked.
  Fifth, it finds the command: a shell function, a built-in command, or a program file in one of the
  folders listed in the PATH variable. And sixth, it runs it, with the expanded words as its arguments,
  and waits for its exit status.
mark: [[read the line, split into words and operators], ~, ~, redirections, ["brace expansion {a,b}", "tilde, $variables, $((math)), $(commands)", "word splitting (unquoted results only)", "pathname expansion *, ?, [...]", quote removal], "brace expansion {a,b}", "tilde, $variables, $((math)), $(commands)", "word splitting (unquoted results only)", "pathname expansion *, ?, [...]", quote removal, redirections, find the command and run it, ~]
```

Three rules explain most of what you will meet. First, only three steps can turn one word into
several: brace expansion, word splitting, and pathname expansion.

Second, **word splitting** only touches the results of `$variables`, `$(commands)` and arithmetic
that were *not* inside double quotes. A variable holding `a   b` becomes two words when unquoted,
but stays one word as `"$x"`.

Third, a filename pattern (a **glob** such as `*.log`) that matches nothing is left as typed by
default. That is why a command can end up receiving a literal `*.log`.

```play
zoom: same
say: >-
  Three rules explain most of what you'll meet. First, only three steps can turn one word into several:
  brace expansion, word splitting, and pathname expansion. Second, word splitting only touches the results
  of variables, command substitutions and arithmetic that were not inside double quotes. A variable holding
  a, spaces, b becomes two words when it's unquoted, but stays one word inside double quotes. Third, a
  filename pattern, a glob such as star dot log, that matches nothing is left as typed, by default. That's
  why a command can end up receiving a literal star dot log.
mark: [(none), ["brace expansion {a,b}", "word splitting (unquoted results only)", "pathname expansion *, ?, [...]"], "word splitting (unquoted results only)", ~, "pathname expansion *, ?, [...]", ~]
```

```play
zoom: next
say: >-
  Watch one line go through. Suppose alice's home is /home/alice, and the variable WORD holds error. Her
  logs folder holds three files: web-1.log, web-2.log and db-1.log. She types this line. It counts how many
  lines contain error in each web and database log file, and saves the counts to count.txt instead of
  printing them on screen.
mark: [(none), "$WORD", "~/logs/{web,db}-*.log", (none), "> count.txt"]
```

Watch one line go through. Suppose `alice`'s home is `/home/alice`, the variable `WORD` holds
`error`, and `~/logs` contains `web-1.log`, `web-2.log` and `db-1.log`. She types:

```
grep -c "$WORD" ~/logs/{web,db}-*.log > count.txt
```

This command counts how many lines contain `error` in each web and database log file, and saves the
counts to `count.txt` instead of printing them on screen. You practice each piece of this line in
`shell-files-expansion`, `shell-text-streams`, and `shell-text-regex`.

```play
zoom: next
say: >-
  Piece by piece: grep searches files for lines that match a text pattern. Dash c counts the matching lines
  in each file, instead of printing the lines themselves. Dollar WORD, in double quotes, inserts the value
  of WORD, which is error, and the double quotes prevent word splitting if the value held spaces. The next
  word targets the log files: the tilde is alice's home directory, the braces expand to both prefixes, web
  and db, and star dot log matches every .log file with those prefixes. And greater-than count.txt
  redirects standard output into count.txt, creating or overwriting the file.
mark: [grep, "-c", '"$WORD"', "~/logs/{web,db}-*.log", "> count.txt"]
```

| Part | What it does |
|---|---|
| `grep` | Searches files for lines matching a text pattern. |
| `-c` | Counts matching lines in each file instead of printing the lines themselves. |
| `"$WORD"` | Inserts the value of `WORD` (`error`); double quotes prevent word splitting if the value contained spaces. |
| `~/logs/{web,db}-*.log` | Targets the log files: `~` is Alice's home directory, `{web,db}` expands to both prefixes, and `*.log` matches every `.log` file with those prefixes. |
| `> count.txt` | Redirects standard output into `count.txt`, creating or overwriting the file. |

```play
show: next
say: >-
  Now step through what bash does with it: one column for each step, and one row for each word. bash reads
  the line, and cuts it at unquoted spaces. The greater-than sign is an operator, so greater-than count.txt
  is set aside, for later. Four words remain. Brace expansion makes one word per choice inside the braces,
  so word four becomes two words. Nothing is checked against the disk yet. Then tilde and variable
  expansion: a tilde at the start of a word becomes alice's home, /home/alice, and dollar WORD becomes
  error. The double quotes are still there. Word splitting looks only at unquoted results of expansions.
  The one expansion here, dollar WORD, was inside double quotes, so nothing is split. Pathname expansion:
  each word with an unquoted star is a pattern, replaced by the sorted names that match. web dash star
  matches two files, so now there are six words. Quote removal takes away the quote characters she typed,
  so word three is now plain error. Then the redirection: bash opens count.txt for writing, emptying it,
  and makes it grep's output. grep isn't a function or a builtin, so bash searches PATH, and finds
  /usr/bin/grep. grep starts with six words: no brace, no tilde, no dollar sign and no star. To count the
  words yourself, printf can print each argument it gets in square brackets, one per line. The counts went
  to count.txt, one per file, and these empty test logs hold no error lines.
card: [0, 1, ~, ~, 2, ~, 3, ~, 4, ~, 5, ~, 6, 7, ~, ~, 8, ~]
mark: [(none), grep, "> count.txt", [grep, "-c", '"$WORD"', "~/logs/{web,db}-*.log"], ["~/logs/web-*.log", "~/logs/db-*.log"], ~, ['"error"', "…/logs/web-*.log", "…/logs/db-*.log"], '"error"', "no split: quoted", ~, ["…/logs/web-1.log", "…/logs/web-2.log", "…/logs/db-1.log"], ~, error, count.txt = stdout, /usr/bin/grep, [/usr/bin/grep, "-c", error, "…/logs/web-1.log", "…/logs/web-2.log", "…/logs/db-1.log"], ["[grep]", "[-c]", "[error]"], ~]
```

```show
title: One line, from what you type to what grep receives
text: Step through bash's steps, one column per step, and watch the words change. Each row is one word of the line.
simplifies: "The in-between forms follow bash(1)'s order of expansions; only the start and the end were printed in the run. /home/alice is cut to … in the cells, and the redirection really happens in the new process just before it becomes grep."
scene:
  - type: lanes
    from: "throwaway run as alice on shell-files-expansion's srv1, bash 5.2.37 (Dec 21)"
    lanes: [{w1: word 1}, {w2: word 2}, {w3: word 3}, {w4: word 4}, {w5: word 5}, {w6: word 6}, {rd: "set aside"}]
    slots: [{typed: "1 cut at spaces"}, {brace: "2 braces { }"}, {tv: "3 ~ and $WORD"}, {split: "4 split again?"}, {glob: "5 file names (glob)"}, {quote: "6 quotes removed"}, {run: "7 grep starts"}]
  - {type: terminal, host: "alice@srv1: ~", prompt: "$", from: "throwaway run as alice on shell-files-expansion's srv1, bash 5.2.37 (Dec 21)"}
simulate:
  - caption: bash reads the line and cuts it at unquoted spaces. The > is an operator, so "> count.txt" is set aside for later. Four words remain.
    pins: {now: typed}
    mark: {w1.typed: grep, w2.typed: "-c", w3.typed: "\"$WORD\"", w4.typed: "~/logs/{web,db}-*.log", rd.typed: {text: "> count.txt", tone: muted}}
  - caption: Brace expansion makes one word per choice inside the braces. Word 4 becomes two words. Nothing is checked against the disk yet.
    pins: {now: brace}
    mark: {w4.brace: "~/logs/web-*.log", w5.brace: "~/logs/db-*.log"}
  - caption: Tilde and variable expansion. A ~ at the start of a word becomes alice's home, /home/alice, and $WORD becomes error. The double quotes are still there.
    pins: {now: tv}
    mark: {w3.tv: "\"error\"", w4.tv: "…/logs/web-*.log", w5.tv: "…/logs/db-*.log"}
  - caption: Word splitting looks only at unquoted results of expansions. The one expansion here, $WORD, was inside double quotes, so nothing is split.
    pins: {now: split}
    mark: {w3.split: {text: "no split: quoted", tone: muted}}
  - caption: Pathname expansion. Each word with an unquoted * is a pattern, replaced by the sorted names that match. web-* matches two files, so now there are six words.
    pins: {now: glob}
    mark: {w4.glob: "…/logs/web-1.log", w5.glob: "…/logs/web-2.log", w6.glob: "…/logs/db-1.log"}
  - caption: Quote removal takes away the quote characters she typed. Word 3 is now plain error.
    pins: {now: quote}
    mark: {w3.quote: {text: error, tone: ok}}
  - caption: "The redirection: bash opens count.txt for writing, emptying it, and makes it grep's output (stdout). With set -x on, bash prints the command after every expansion, with a + in front: six words, no brace, tilde, $ or star."
    pins: {now: run}
    mark: {rd.run: {text: "count.txt = stdout", tone: info}, w1.run: {text: "/usr/bin/grep", tone: ok}}
    run:
      cmd: set -x; grep -c "$WORD" ~/logs/{web,db}-*.log > count.txt; set +x
      out: |
        + grep -c error /home/alice/logs/web-1.log /home/alice/logs/web-2.log /home/alice/logs/db-1.log
        + set +x
      hl: {"grep -c error /home/alice/logs/web-1.log /home/alice/logs/web-2.log /home/alice/logs/db-1.log": ok}
  - caption: printf '[%s]\n' prints each argument it gets in brackets, one per line, so you can count them. The output went to count.txt, one count per file; these empty test logs hold no error lines.
    pins: {now: null}
    run:
      cmd: "printf '[%s]\\n' grep -c \"$WORD\" ~/logs/{web,db}-*.log; cat count.txt"
      out: |
        [grep]
        [-c]
        [error]
        [/home/alice/logs/web-1.log]
        [/home/alice/logs/web-2.log]
        [/home/alice/logs/db-1.log]
        /home/alice/logs/web-1.log:0
        /home/alice/logs/web-2.log:0
        /home/alice/logs/db-1.log:0
      hl: {"[error]": ok, "[/home/alice/logs/db-1.log]": info}
```

You can always inspect the final words before a command acts on them. Put `echo` in front of a line
to print the expanded arguments as text instead of running the command. Or run `set -x` (`set`
changes shell options, and `-x` turns on tracing) so bash prints each command after expansion with
a `+` in front before running it; `set +x` turns tracing back off. You run both in
`shell-files-expansion` and `shell-files-find`.

```play
show: One line, from what you type to what grep receives
say: >-
  You can always look at the final words before a command acts on them. Put echo in front of a line, and
  it prints the expanded arguments as text, instead of running the command. Or run set dash x, and bash
  prints each command after expansion, with a plus sign in front, before it runs it. Set plus x turns the
  tracing back off. You run both in the shell-files labs on expansion and on find.
card: [{still: 7}]
mark: [(none)]
```

```play
show: One line, from what you type to what grep receives
think: 4
wait: 1
say: >-
  Now try one. A variable F holds my report.txt, with a space in it. Which line hands rm exactly one
  argument: rm dollar F, or rm with dollar F in double quotes?
card: [{still: 4}]
mark: ["no split: quoted"]
```

```play
show: One line, from what you type to what grep receives
say: >-
  The one in double quotes. Inside double quotes, the result of dollar F isn't split, so it stays one word:
  my report.txt. Unquoted, it's split at the space into my and report.txt, and rm tries to remove two
  files. And in single quotes there's no expansion at all: rm would get dollar F itself.
card: [{still: 4}]
mark: ["no split: quoted"]
```

```quiz
question: "A variable F holds 'my report.txt' (with a space). Which line hands rm exactly one argument?"
choices:
  - text: "rm \"$F\""
    correct: true
    why: "Inside double quotes the result of $F isn't word-split, so it stays one word: my report.txt."
  - text: "rm $F"
    why: "Unquoted, the result is split at the space into my and report.txt, and rm tries to remove two files."
  - text: "rm '$F'"
    why: "Single quotes stop expansion completely: rm gets the two characters $F."
```

```quiz
question: "In ~/logs there are no files ending in .txt. What does ls ~/logs/*.txt give ls, by default?"
choices:
  - text: "The word /home/alice/logs/*.txt with the star still in it, so ls says no such file"
    correct: true
    why: "Tilde expansion still happens, but a glob that matches nothing is left unchanged unless nullglob is set."
  - text: "No arguments at all, so ls lists the current directory"
    why: "That's what the nullglob option does, and it's off by default."
  - text: "An error from bash before ls runs"
    why: "Only with the failglob option set; by default bash passes the pattern through."
```

## Everything is a file (until it isn't)

If a program needed separate code to read from a disk, a keyboard, and another program, small tools
could not be wired together. Unix's answer, which Linux keeps, avoids that: almost everything looks
like a **file**. It has a name in the tree, and a program can open, read, and write it with the same few
system calls.

When a program opens something, the kernel hands back a small number called a **file descriptor**.
From then on, reading and writing work the same whatever sits behind that number. Every program
starts with three file descriptors already open: `0` for standard input (stdin), `1` for standard
output (stdout), and `2` for standard error (stderr).

```play
zoom: next
say: >-
  If a program needed separate code to read from a disk, from a keyboard and from another program, small
  tools couldn't be wired together. Unix's answer, which Linux keeps, avoids that: almost everything looks
  like a file. It has a name in the tree, and a program can open, read and write it with the same few system
  calls. When a program opens something, the kernel hands back a small number called a file descriptor.
  From then on, reading and writing work the same, whatever sits behind that number. Every program starts
  with three file descriptors already open: zero for standard input, one for standard output, and two for
  standard error. Here's what can sit behind one. A regular file, like /etc/hostname, is bytes on a disk.
  A directory, like /var/log, is a list of names, each pointing at a file's internal record on disk, its
  inode. A device, like /dev/null, is the kernel itself: writes are thrown away, and reads return end of
  file. Kernel information, under /proc and /sys, has no disk at all: the kernel makes up the contents when
  you read them. That's why so much of Linux can be inspected with cat. A pipe, the bar in a pipeline, is a
  one-way channel in the kernel, with a file descriptor for each end. And your terminal, /dev/pts/0, is the
  pseudoterminal from the previous section.
mark: [(none), ~, ~, ~, ~, ~, What it is, A regular file, A directory, A device, Kernel information, ~, A pipe, Your terminal]
```

| What it is | Looks like | Behind it |
|---|---|---|
| A regular file | `/etc/hostname` | bytes on a disk |
| A directory | `/var/log` | a list of names, each pointing at a file's internal record on disk (its **inode**) |
| A device | `/dev/null` | the kernel: writes are thrown away, reads return end of file |
| Kernel information | `/proc/1/status`, `/sys/class/net` | no disk at all: the kernel makes up the contents when you read |
| A pipe | the `\|` in a pipeline | a one-way channel in the kernel with two file descriptors, one per end |
| Your terminal | `/dev/pts/0` | the pseudoterminal from the previous section |

That is why a pipeline works with any program. `grep` writes to file descriptor 1 the same way
whether it points to the terminal, a file, or a pipe into `sort`. It is also why so much of Linux
can be inspected with `cat`: `/proc` is described as "a pseudo-filesystem which provides an
interface to kernel data structures".

```play
show: Same write, four destinations
say: >-
  That's also why a pipeline works with any program. grep writes to file descriptor one the same way,
  whether it points at the terminal, a file, or a pipe into sort. With no redirection, file descriptor one
  is the terminal bash was using, so the lines appear on screen. With greater-than count.txt, bash opened
  the file as file descriptor one first, so the same write now lands in the file. With greater-than
  /dev/null, file descriptor one is the null device: the kernel accepts the bytes, and throws them away.
  And with a pipe into sort, file descriptor one is the write end of a pipe, and sort reads the other end
  as its standard input. What file descriptor one is was decided before grep even started.
card: [0, ~, 1, 2, 3, 4, ~]
mark: ["grep · grep (fd 1)", ["tty · /dev/pts/0", "file · count.txt", "sort · sort via pipe"], "tty · /dev/pts/0", "file · count.txt", "devnull · /dev/null", "sort · sort via pipe", "grep · grep (fd 1)"]
```

Where the idea stops being true matters too. A **network interface** such as `eth1` has no file in
`/dev`. Instead, a program creates a **socket** with its own system call and names the interface
through it. A socket is not opened from a path, though it still returns a file descriptor.
`/sys/class/net` does list the interfaces as links into the kernel's device tree, but only for
reading settings, not for sending packets. Network connections are sockets too. So "everything is a
file descriptor once you have it" is nearer the truth than "everything has a file name".

```play
zoom: next
say: >-
  Where the idea stops being true matters too. A network interface such as eth1 has no file in /dev.
  Instead, a program creates a socket, with its own system call, and names the interface through it. A
  socket isn't opened from a path, but it still returns a file descriptor. /sys/class/net does list the
  interfaces, as links into the kernel's device tree, but only for reading settings, not for sending
  packets. Network connections are sockets too. So "everything is a file descriptor, once you have it" is
  nearer the truth than "everything has a file name".
mark: [(none), "eth1: no file in /dev", "the socket system call", "a file descriptor", "/sys/class/net: read settings only", "a socket: no path", "a file descriptor"]
```

```mermaid
flowchart LR
  P["a program"] -->|"open a path"| F["a file, a device, a pipe"]
  P -->|"the socket system call"| S["a socket: no path"]
  F --> FD["a file descriptor"]
  S --> FD
  S --> E["eth1: no file in /dev"]
  N["/sys/class/net: read settings only"] -.-> E
```

```show
title: Same write, four destinations
text: grep always writes its results to file descriptor 1. What fd 1 is was decided before grep started.
simplifies: The four runs are drawn side by side; each would be a separate command line.
stage:
  nodes:
    grep: {at: [60, 140], icon: "⚙", label: "grep (fd 1)"}
    kernel: {at: [280, 140], icon: "🧠", label: kernel}
    tty: {at: [520, 20], icon: "🖥", label: /dev/pts/0}
    file: {at: [520, 105], icon: "📄", label: count.txt}
    devnull: {at: [520, 190], icon: "🕳", label: /dev/null}
    sort: {at: [520, 275], icon: "⚙", label: sort via pipe}
  links: [grep-kernel, kernel-tty, kernel-file, kernel-devnull, kernel-sort]
simulate:
  - caption: No redirection. fd 1 is the terminal bash was using, so the lines appear on screen.
    send: [{path: [grep, kernel, tty], label: "write(1, …)", color: "#c2255c"}]
  - caption: With > count.txt, bash opened the file as fd 1 first. The same write now lands in the file.
    send: [{path: [grep, kernel, file], label: "write(1, …)", color: "#c2255c"}]
  - caption: With > /dev/null, fd 1 is the null device. The kernel accepts the bytes and throws them away.
    send: [{path: [grep, kernel, devnull], label: "write(1, …)", color: "#c2255c", drop: discarded}]
  - caption: With | sort, fd 1 is the write end of a pipe. sort reads the other end as its standard input.
    send: [{path: [grep, kernel, sort], label: "write(1, …)", color: "#c2255c"}]
```

```quiz
question: "Which of these can't you reach by opening a path?"
choices:
  - text: "The network interface eth1, to send packets on it"
    correct: true
    why: "Network interfaces have no /dev file. Programs use a socket, made with the socket system call, and name the interface."
  - text: "The kernel's view of process 1"
    why: "/proc/1/ is a directory of readable files the kernel fills in on demand."
  - text: "The device that discards everything"
    why: "That's /dev/null, a character device with a path like any file."
```

## The map: where things live

If every distribution put settings and logs wherever it liked, you would be lost on every new
server. Instead, every Linux system shares one tree starting at `/`, with every disk attached
somewhere inside it.

Programs and people agree where files go through the **Filesystem Hierarchy Standard (FHS)**,
version 3.0, kept by the Linux Foundation. Knowing the map means you can walk up to a server you
have never seen and find a service's settings and logs in seconds.

```play
zoom: next
say: >-
  If every distribution put settings and logs wherever it liked, you'd be lost on every new server.
  Instead, every Linux system shares one tree that starts at a single slash, with every disk attached
  somewhere inside it. Programs and people agree where files go through the Filesystem Hierarchy Standard,
  the FHS, version 3.0, kept by the Linux Foundation. Knowing the map means you can walk up to a server
  you've never seen, and find a service's settings and logs in seconds. /etc holds this host's
  configuration, in small text files: it's where you look to see how a service is set up. /var holds data
  that changes as the system runs: logs, a program's state, and queues. It's also where you look for a full
  disk. /usr holds the programs and their read-only files, which can be shared between machines. /usr/local
  holds software installed by hand on this host, outside the package manager. /opt holds add-on packages
  that bring their own folder, like a vendor's application. Users' own files live in /home, and root's home
  is apart, in /root. /srv holds data this server serves to others, like a web site or a file share. /tmp
  and /run hold temporary files, and state since boot, like process numbers and sockets. /dev, /proc and
  /sys are device files and the kernel's live views, not on disk. And /boot holds the kernel and what the
  boot loader needs, though it isn't in the lab containers.
mark: [(none), ~, ~, [/etc, /var], /etc, /var, ~, /usr, /usr/local, /opt, "/home, /root", /srv, "/tmp, /run", "/dev, /proc, /sys", /boot]
```

| Path | Holds | You'll look here for |
|---|---|---|
| `/etc` | this host's configuration, small text files | "how is this service set up?" |
| `/var` | data that changes as the system runs: `/var/log`, `/var/lib`, `/var/spool` | logs, a program's state, queues, a full disk |
| `/usr` | programs and their read-only files, shareable between machines | `/usr/bin`, `/usr/share/man`, `/usr/share/doc` |
| `/usr/local` | software installed by hand on this host, outside the package manager | a tool someone built here |
| `/opt` | add-on packages that bring their own folder | a vendor's application |
| `/home`, `/root` | users' own files; root's home is apart | your scripts and notes |
| `/srv` | data this server serves to others | a web site, a file share |
| `/tmp`, `/run` | temporary files; state since boot (process numbers, sockets) | lock files and Process Identifier (PID) files |
| `/dev`, `/proc`, `/sys` | device files and the kernel's live views, not on disk | devices, processes, hardware |
| `/boot` | the kernel and what the boot loader needs | (not in lab containers) |

The split to remember is **static against variable**. `/etc` and `/usr` change only when someone
changes the system. `/var` grows by itself, so it is the first place to look when a disk fills. On
Debian, `/bin` is a link to `/usr/bin`; `shell-files-tree` shows why.

The card below follows one real service, the nginx web server, through the tree. Its file list
comes from `dpkg -L nginx-common nginx`: `dpkg` is Debian's low-level package tool from the table
above, `-L` asks it to list every file a package installed, and `nginx-common` and `nginx` name the
two packages nginx comes in. The last step also uses `ls -ld /run/nginx.pid`: `-l` prints the long
form, and `-d` shows the entry itself rather than a directory's contents. You run `ls -ld` in
`shell-files-tree`.

```play
zoom: same
say: >-
  The split to remember is static against variable. /etc and /usr change only when someone changes the
  system. /var grows by itself, so it's the first place to look when a disk fills. On Debian, /bin is a link
  to /usr/bin, and the shell-files-tree lab shows why.
mark: [[/etc, /usr, /var], [/etc, /usr], /var, /usr]
```

```play
show: next
say: >-
  Here's one real service, nginx, spread across the tree, just as its Debian package put it. Step through
  it folder by folder, as dpkg dash L lists them: dash L asks dpkg for every file a package installed. The
  program itself: dpkg put the nginx binary in
  /usr/sbin, with the programs only root normally runs. It's read-only while it runs. systemd's recipe for
  starting it, the unit file, comes with the package too, under /usr/lib/systemd/system. Its settings go
  under /etc/nginx: nginx.conf, and the default site. This is where an administrator edits it. The package
  also makes two empty folders under /var: /var/log/nginx for its logs, owned by group adm, and
  /var/lib/nginx for its working state. These grow while it runs. /run holds what only makes sense while
  the system is up, such as a running program's PID file. dpkg dash L lists nothing there: nginx wasn't
  started, and /run starts empty at every boot.
card: [0, ~, 1, ~, 2, 3, ~, 4, ~, 5, ~]
mark: [(none), ~, sbin/nginx, ~, …/system/nginx.service, [nginx.conf, sites-available/default], nginx.conf, [log/nginx/, lib/nginx/], log/nginx/, run/ (since boot), ~]
```

```show
title: One service, spread across the tree
text: "Step through where the nginx package put its files, folder by folder, as dpkg -L lists them."
simplifies: "A selection of the paths dpkg -L lists for nginx and nginx-common: most of /etc/nginx's files, the init script and the logrotate file are left out."
scene:
  type: tree
  from: "throwaway run on systemd-units-services' srv1: dpkg -L nginx-common nginx, nginx 1.26.3 (Dec 21)"
  nodes:
    - {id: top, label: "/"}
    - {id: etc, parent: top, label: "etc/ (settings)"}
    - {id: etcn, parent: etc, label: nginx/, hidden: true}
    - {id: conf, parent: etcn, label: nginx.conf, hidden: true}
    - {id: site, parent: etcn, label: sites-available/default, hidden: true}
    - {id: usr, parent: top, label: "usr/ (programs)"}
    - {id: sbin, parent: usr, label: sbin/nginx, hidden: true}
    - {id: unit, parent: usr, label: …/system/nginx.service, hidden: true}
    - {id: var, parent: top, label: "var/ (changing data)"}
    - {id: vlog, parent: var, label: log/nginx/, hidden: true}
    - {id: vlib, parent: var, label: lib/nginx/, hidden: true}
    - {id: run, parent: top, label: "run/ (since boot)"}
simulate:
  - caption: "The program itself: dpkg put the nginx binary in /usr/sbin, with the programs only root normally runs. It is read-only while it runs."
    add: [sbin]
    mark: {sbin: {text: the program, tone: info}}
  - caption: "systemd's recipe for starting it, the unit file, comes with the package too, under /usr/lib/systemd/system."
    add: [unit]
    mark: {unit: {text: start recipe (unit), tone: info}}
  - caption: "Its settings go under /etc/nginx: nginx.conf, and the default site. This is where an administrator edits it."
    add: [etcn, conf, site]
    mark: {conf: {text: you edit this, tone: ok}}
  - caption: "The package also makes two empty folders under /var: /var/log/nginx for its logs, owned by group adm, and /var/lib/nginx for its working state. These grow while it runs."
    add: [vlog, vlib]
    mark: {vlog: {text: grows all day, tone: warn}, vlib: {text: state, tone: info}}
  - caption: "/run holds what only makes sense while the system is up, such as a running program's PID file. dpkg -L lists nothing there, and ls -ld /run/nginx.pid said No such file: nginx wasn't started, and /run starts empty at every boot."
    mark: {run: {text: "no nginx.pid yet", tone: muted}}
```

```play
show: One service, spread across the tree
say: >-
  So when a service misbehaves after someone changed it yesterday, look in /etc first, for its
  configuration. Then look under /var/log, for what it says. Settings live in /etc and logs under
  /var/log, on every distribution that follows the FHS.
card: [{still: 5}]
mark: [nginx.conf, log/nginx/, [nginx.conf, log/nginx/]]
```

```quiz
question: "A service misbehaves after someone changed it yesterday. Where do you look first, and second?"
choices:
  - text: "/etc for its configuration, then /var/log for what it says"
    correct: true
    why: "Settings live in /etc and logs under /var/log, on every distribution that follows the FHS."
  - text: "/usr/bin for its configuration, then /tmp for its logs"
    why: "/usr/bin holds programs, not settings; /tmp is for temporary files that can vanish."
  - text: "/proc for its configuration, then /home for its logs"
    why: "/proc is the kernel's live view, and /home is users' own files."
```

## Why servers are run from a shell

Servers have graphical tools, but administrators mostly type, for three plain reasons.

* **It works from anywhere.** A server is usually in a rack or a cloud far away, with no screen.
  `ssh` gives you a shell on it over the network, encrypted, on a slow link or from a phone. The
  `linux-security` module covers it in depth, starting with `hardening-ssh-keys`.
* **It can be written down and repeated.** A line you typed once can go into a script, a runbook, a
  ticket or a scheduled job and run the same way tomorrow, on a hundred machines. You can't paste a
  mouse click into a ticket.
* **It is the same on every box.** bash, the GNU tools and the file tree are the same on Debian,
  Ubuntu and RHEL, as the distributions section showed, from a container like `srv1` to a full
  server. Learn them once and they work on each, even on a machine so broken that nothing graphical
  starts.

```play
zoom: next
say: >-
  Servers have graphical tools, but administrators mostly type, for three plain reasons. First, it works
  from anywhere. A server is usually in a rack or a cloud far away, with no screen. ssh gives you a shell
  on it over the network, encrypted, on a slow link or even from a phone. The linux-security module covers
  it in depth.
  Second, it can be written down and repeated. A line you typed once can go into a script, a runbook, a
  ticket or a scheduled job, and run the same way tomorrow, on a hundred machines. You can't paste a mouse
  click into a ticket. Third, it's the same on every box. bash, the GNU tools and the file tree are the same
  on Debian, Ubuntu and RHEL, from a container like srv1 to a full server. Learn them once, and they work on
  each, even on a machine so broken that nothing graphical starts.
mark: [(none), "it works from anywhere", ~, "ssh: a shell over the network, encrypted", ~, "it can be written down and repeated", "a script, a runbook, a ticket, a scheduled job", ~, "it is the same on every box", "bash, the GNU tools, the file tree", ~]
```

```mermaid
flowchart LR
  A["it works from anywhere"] --- A1["ssh: a shell over the network, encrypted"]
  B["it can be written down and repeated"] --- B1["a script, a runbook, a ticket, a scheduled job"]
  C["it is the same on every box"] --- C1["bash, the GNU tools, the file tree"]
```

```play
show: next
say: >-
  Here are all three at once: an administrator checks the same thing on three servers, from a laptop. Over
  ssh, they run one line on web1 that counts errors in its log. The shell there expands and runs it exactly
  as on srv1. The same line, unchanged, on web2: no menus to find, and no screens that differ between
  versions. And on db1. Put the three lines in a loop in a script, and the check runs itself every night.
card: [0, 1, ~, 2, 3, ~]
mark: ["admin · admin laptop", web1, ~, web2, db1, ~]
```

```show
title: One command, many servers
text: An administrator checks the same thing on three servers from a laptop.
simplifies: "Each ssh session is drawn as one arrow; logging in and the encryption are left out. The three servers are made up for the picture, so their counts are not shown."
stage:
  nodes:
    admin: {at: [60, 140], icon: "💻", label: admin laptop}
    s1: {at: [400, 30], kind: server, label: web1}
    s2: {at: [400, 140], kind: server, label: web2}
    s3: {at: [400, 250], kind: server, label: db1}
  links: [admin-s1, admin-s2, admin-s3]
tables:
  "the same question everywhere":
    columns: [server, ran]
    rows: []
simulate:
  - caption: Over ssh, the administrator runs one line on web1 that counts errors in its log. The shell there expands and runs it exactly as on srv1.
    send: [{from: admin, to: s1, label: "ssh: grep -c …", color: "#1c7ed6"}, {from: s1, to: admin, label: "its count", color: "#c2255c", at: 0.8}]
    tables: {"the same question everywhere": {set: [[web1, "grep -c error …"]]}}
  - caption: The same line, unchanged, on web2. No menus to find, no screens that differ between versions.
    send: [{from: admin, to: s2, label: "ssh: grep -c …", color: "#1c7ed6"}, {from: s2, to: admin, label: "its count", color: "#c2255c", at: 0.8}]
    tables: {"the same question everywhere": {set: [[web2, "grep -c error …"]]}}
  - caption: And on db1. Put the three lines in a loop in a script and the check runs itself every night.
    send: [{from: admin, to: s3, label: "ssh: grep -c …", color: "#1c7ed6"}, {from: s3, to: admin, label: "its count", color: "#c2255c", at: 0.8}]
    tables: {"the same question everywhere": {set: [[db1, "grep -c error …"]]}}
```

## This module's labs, and the certifications

The module opens with `shell-first-steps`, on a tiny network of two hosts and a router (`h1`, `r1`
and `h2`). Every lab after it runs on the same two hosts: `srv1` (192.168.1.10), the Debian 13
server you look after, and `ws1` (192.168.1.20), a workstation on the same Local Area Network
(LAN). Two more reading lessons, like this one, sit between the labs.

```play
zoom: next
say: >-
  The module opens with shell-first-steps, on a tiny network of two hosts and a router. There you type your
  first commands and ask for help, read files and output with grep and pipes, and meet root, permissions
  and processes. Every lab after it runs on the same two hosts: srv1, at 192.168.1.10, the Debian 13 server
  you look after, and ws1, at 192.168.1.20, a workstation on the same LAN. Next comes a reading lesson on
  what the shell does with a command line: the expansion order, the command search, and how a program
  starts and ends. In shell-files, you read the tree on a
  live host and every field of `ls -l`, let bash expand names, see the inode under every name, make hard
  and symbolic links, and find files by name, size, age and permissions. In shell-text, you send output
  where you want it, search with regular expressions, cut, sort, count and rewrite text, and edit files in
  vim and nano. In shell-environment, you read man pages and other help, work with shell and environment
  variables and how PATH finds a command, see the files a new shell reads at start, and make archives with
  tar. A second reading lesson is on backups that restore: tar, rsync and disk images. And
  shell-troubleshooting gives you tickets with hidden faults on srv1: a command one user can't run, a
  script that can't find a file, a report that comes out empty, and a backup folder that keeps growing.
mark: [shell-first-steps, ~, (none), shell-reading-how-commands-run, shell-files, shell-text, shell-environment, shell-reading-backups, shell-troubleshooting]
```

| Series or lesson | What you'll do |
|---|---|
| `shell-first-steps` | type your first commands and ask for help; read files and output with `grep`, pipes and redirection; root, permissions, editing a file with vi, and finding and stopping a process |
| `shell-reading-how-commands-run` | a reading lesson: how bash turns a typed line into running programs, from the expansion order through the command search to the exit status, and how each step shows when it goes wrong |
| `shell-files` | read the tree on a live host and every field of `ls -l`; let bash expand names (globs, braces, quotes); see the inode under every name and make hard and symbolic links; find files by name, size, age and permissions |
| `shell-text` | send output where you want it (file descriptors, `>`, `2>&1`, pipes); search with regular expressions; cut, sort, count and rewrite text with `sort`, `uniq`, `sed` and `awk`; edit files in vim and nano |
| `shell-environment` | read man pages and other help; shell and environment variables and how `PATH` finds a command; the files a new shell reads at start; archives with `tar` and compression |
| `shell-reading-backups` | a reading lesson: backups that restore, with GNU tar, rsync and disk images, and how to test, keep and schedule them |
| `shell-troubleshooting` | tickets with hidden faults on `srv1`: a command one user can't run, a script that can't find a file, a report that comes out empty, a backup folder that keeps growing |

Three well-known certifications cover these skills. PYITE maps only the topics; it has no exam
content. The objectives were read on 15 December 2026.

```play
zoom: next
say: >-
  Three well-known certifications cover these skills. PYITE maps only the topics, and has no exam content.
  LPIC-1, from the Linux Professional Institute, covers the command line, text filters, file management,
  streams and pipes, regular expressions, editing, links, the file tree, and the shell environment. Red
  Hat's RHCSA lists them under understand and use essential tools. And the Linux Foundation's LFCS counts
  essential commands as twenty percent of its exam.
mark: [(none), ~, "Linux Professional Institute (LPI) LPIC-1, exams 101-500 and 102-500, objectives version 5.0", "Red Hat Certified System Administrator (RHCSA), EX200, on RHEL 10", "Linux Foundation Certified System Administrator (LFCS)"]
```

| Certification | Objectives this module covers |
|---|---|
| Linux Professional Institute (LPI) LPIC-1, exams 101-500 and 102-500, objectives version 5.0 | 103.1 Work on the command line; 103.2 Process text streams using filters; 103.3 Perform basic file management; 103.4 Use streams, pipes and redirects; 103.7 Search text files using regular expressions; 103.8 Basic file editing; 104.6 Create and change hard and symbolic links; 104.7 Find system files and place files in the correct location; 105.1 Customize and use the shell environment (exam 102) |
| Red Hat Certified System Administrator (RHCSA), EX200, on RHEL 10 | "Understand and use essential tools": the shell prompt, input-output redirection, grep and regular expressions, tar with gzip and bzip2, creating and editing text files, managing files and directories, hard and soft links, and system documentation (man, info, `/usr/share/doc`). Its permission and user-switching items come in `linux-users`, and SSH in `linux-security` |
| Linux Foundation Certified System Administrator (LFCS) | "Essential Commands" (20% of the exam). Its listed items (Git, services, performance, disk space, certificates) assume this module's shell skills; disk space comes up in `shell-troubleshooting`, the rest in later modules. The exam is "independent of distribution-specific tasks" |

| LPIC-1 objective | Where in this module |
|---|---|
| 103.1, 105.1 | `shell-first-steps-commands`, `shell-reading-how-commands-run`, `shell-environment-docs`, `shell-environment-variables`, `shell-environment-startup-files` |
| 103.2, 103.7 | `shell-text-filters`, `shell-text-regex` |
| 103.3 | `shell-first-steps-commands`, `shell-files-expansion`, `shell-files-find`, `shell-environment-archives`, `shell-reading-backups` |
| 103.4 | `shell-first-steps-files-and-pipes`, `shell-text-streams` |
| 103.8 | `shell-text-editing` |
| 104.6 | `shell-files-links` |
| 104.7 | `shell-files-tree`, `shell-files-find` |

After this module, `linux-users` (accounts, groups, and permissions) and `linux-systemd`
(processes, services, and systemd) build directly on it. Every later Linux module uses all three.

## Check your understanding

1. Someone says "Ubuntu and RHEL are different operating systems, so nothing you learn on one
   works on the other." What would you tell them?

   <details class="deeper"><summary>Answer</summary>

   Both run the Linux kernel with the same bash, GNU tools, systemd, and file tree. What differs is
   mostly packaging (`apt` and `.deb` against `dnf` and RPM) and release timing. Defaults also
   differ, such as the security module (AppArmor on Ubuntu, SELinux on RHEL), along with some
   package and file names.

   </details>

2. You type `cp *.conf /backup` in a folder with three `.conf` files. How many arguments does `cp`
   receive, and who found the files?

   <details class="deeper"><summary>Answer</summary>

   Four: the three file names and `/backup`. bash found the files during pathname expansion, before
   `cp` started; `cp` never saw the star.

   </details>

3. A variable `DIR` holds `/srv/old files`. Why does `ls $DIR` fail, and what fixes it?

   <details class="deeper"><summary>Answer</summary>

   Unquoted, the result of `$DIR` is word-split at the space, so `ls` gets `/srv/old` and `files`.
   `ls "$DIR"` keeps it one word, because word splitting skips results inside double quotes.

   </details>

4. Your terminal is running a long `ping` and you press Ctrl-C. Which part turns the key into a
   signal, and who receives it?

   <details class="deeper"><summary>Answer</summary>

   The kernel's terminal driver turns the interrupt character into `SIGINT` and sends it to the
   terminal's foreground process group, which is `ping`'s. bash is not in it, so it survives and
   prints a new prompt.

   </details>

5. A disk on a server keeps filling up. Which part of the tree do you look at first, and why?

   <details class="deeper"><summary>Answer</summary>

   `/var`, and `/var/log` in particular: it holds the data that grows while the system runs, while
   `/etc` and `/usr` only change when someone changes the system.

   </details>

## Where you'll see this

- `basics-linux-scripting`: the small loop you already wrote in the basics module.
- `shell-first-steps-commands`, `shell-first-steps-files-and-pipes`, `shell-first-steps-users-processes`: your first commands, pipes, permissions and processes, and the Ctrl-C run on `h1`.
- `shell-reading-how-commands-run`: the reading lesson that takes the line-reading steps further, to the command search, the exit status and pipelines.
- `shell-files-tree`: the FHS on a live host, `ls -l` field by field, and the tally service across the tree.
- `shell-files-expansion`: globs, braces, tilde, variables and quotes, seen with `echo` and `set -x`.
- `shell-files-links`: the inode under every name, hard and symbolic links.
- `shell-files-find`: finding files by name, type, size, age and owner.
- `shell-text-streams`: file descriptors 0, 1 and 2, redirection, `/dev/null` and pipes.
- `shell-text-regex`, `shell-text-filters`, `shell-text-editing`: searching, filtering and editing text.
- `shell-environment-docs`, `shell-environment-variables`, `shell-environment-startup-files`, `shell-environment-archives`: help, `PATH`, startup files and archives.
- `shell-reading-backups`: the reading lesson on backups that restore.
- `shell-troubleshooting`: the module's troubleshooting lab, with faults to find yourself.
- `users-primer` (`linux-users`) and `systemd-primer` (`linux-systemd`): the next modules.
- `hardening-ssh-keys` (`linux-security`): `ssh` in depth.

## Reference

- Linus Benedict Torvalds, ["What would you like to see most in minix?"](https://lwn.net/2001/0823/a/lt-announcement.php3), comp.os.minix, 25 August 1991 (reproduced by LWN): a free operating system for 386(486) AT clones, "just a hobby", brewing since April, bash 1.08 and gcc 1.40 ported
- Richard Stallman, ["Linux and the GNU System"](https://www.gnu.org/gnu/linux-and-gnu.html), GNU Project: the whole GNU system apart from the kernel by the early 1990s, the Hurd far from ready, Linux freed in 1992 and filling the last major gap
- [Linux kernel documentation, admin-guide README](https://docs.kernel.org/admin-guide/README.html): "What is Linux?", the kernel as a Unix clone (kernel and userland).
- [syscalls(2)](https://man7.org/linux/man-pages/man2/syscalls.2.html): system calls as the interface between a program and the kernel (kernel and userland).
- [systemd(1)](https://man7.org/linux/man-pages/man1/systemd.1.html): systemd as system and service manager and process 1 (kernel and userland).
- [Debian wiki: systemd](https://wiki.debian.org/systemd): systemd the default init system since Debian 8 *jessie* (kernel and userland).
- [ls(1)](https://man7.org/linux/man-pages/man1/ls.1.html): `ls` is part of GNU coreutils (kernel and userland).
- [Debian FAQ, chapter 7, Basics of the Debian package management system](https://www.debian.org/doc/manuals/debian-faq/pkg-basics.en.html): `.deb` archives, `dpkg` and its front end `apt` (distributions).
- [Debian Releases](https://www.debian.org/releases/): stable, testing and unstable; Debian 13 *trixie*; the five-year life cycle with two years of LTS (distributions).
- [Debian FAQ, chapter 6, The Debian archives](https://www.debian.org/doc/manuals/debian-faq/ftparchives.en.html): how packages reach testing, the freeze, testing declared stable (distributions, "Going deeper").
- [Debian FAQ, chapter 3, Choosing a Debian distribution](https://www.debian.org/doc/manuals/debian-faq/choosing.en.html): "typically over 1 year between releases" (distributions).
- [Ubuntu release cycle](https://ubuntu.com/about/release-cycle): six-monthly releases, an LTS every two years with five years of standard security maintenance (distributions).
- [Ubuntu Server documentation, AppArmor](https://ubuntu.com/server/docs/how-to/security/apparmor/): AppArmor installed and loaded by default (distributions).
- [Red Hat Enterprise Linux life cycle](https://access.redhat.com/support/policy/updates/errata): the ten-year life cycle of RHEL 8, 9 and 10 (distributions).
- [Red Hat, What is CentOS Stream?](https://www.redhat.com/en/topics/linux/what-is-centos-stream): Fedora upstream of RHEL, RHEL developed in CentOS Stream, Stream becoming the next minor release (distributions).
- [DNF command reference](https://dnf.readthedocs.io/en/latest/command_ref.html): DNF, "a package manager for RPM-based Linux distributions" (distributions).
- [pty(7)](https://man7.org/linux/man-pages/man7/pty.7.html): the pseudoterminal pair and Ctrl-C becoming `SIGINT` for the foreground process group (terminal and shell).
- [termios(3)](https://man7.org/linux/man-pages/man3/termios.3.html): the terminal interface for asynchronous communications ports (serial lines); `VINTR`, Ctrl-C, "Send a SIGINT signal" (terminal and shell).
- [ping(8)](https://manpages.debian.org/trixie/iputils-ping/ping.8.en.html): on `SIGINT`, ping prints a brief summary and exits (terminal and shell).
- [bash(1), GNU Bash 5.3](https://man7.org/linux/man-pages/man1/bash.1.html): JOB CONTROL (foreground process group and keyboard signals), SIGNALS (interactive bash catches `SIGINT`), DEFINITIONS (metacharacters), SIMPLE COMMAND EXPANSION (assignments and redirections saved, words expanded, redirections performed), EXPANSION (the order, process substitution, which expansions add words), Word Splitting, Pathname Expansion (unmatched patterns left unchanged, `nullglob`, `failglob`), Quote Removal, COMMAND EXECUTION (functions, builtins, `PATH` and the hash table) (how bash reads a line).
- [GNU Bash manual, §3.1.1 Shell Operation](https://www.gnu.org/software/bash/manual/html_node/Shell-Operation.html) and [§3.5 Shell Expansions](https://www.gnu.org/software/bash/manual/html_node/Shell-Expansions.html): the same steps and order in the reference manual (how bash reads a line).
- [stdin(3)](https://manpages.debian.org/trixie/manpages-dev/stdin.3.en.html): every program starts with standard input, output and error open, on file descriptors 0, 1 and 2 (everything is a file).
- [proc(5)](https://man7.org/linux/man-pages/man5/proc.5.html): `/proc` as a pseudo-filesystem (everything is a file).
- [null(4)](https://man7.org/linux/man-pages/man4/null.4.html): writes to `/dev/null` discarded, reads return end of file (everything is a file).
- [pipe(2)](https://man7.org/linux/man-pages/man2/pipe.2.html): a pipe as a one-way channel with two file descriptors (everything is a file).
- [socket(2)](https://man7.org/linux/man-pages/man2/socket.2.html) and [netdevice(7)](https://man7.org/linux/man-pages/man7/netdevice.7.html): sockets return a file descriptor; network devices are configured by name through a socket (where it stops).
- [sys_class_net(5)](https://man7.org/linux/man-pages/man5/sys_class_net.5.html): `/sys/class/net` entries as links into `/sys/devices` (where it stops).
- [Filesystem Hierarchy Standard 3.0](https://refspecs.linuxfoundation.org/FHS_3.0/fhs/index.html) and [hier(7)](https://man7.org/linux/man-pages/man7/hier.7.html): the purpose of `/etc`, `/var`, `/usr`, `/usr/local`, `/opt`, `/home`, `/root`, `/srv`, `/tmp`, `/run`, `/dev`, `/proc`, `/sys` and `/boot` (the map).
- [Debian wiki: UsrMerge](https://wiki.debian.org/UsrMerge): `/bin` as a link to `/usr/bin` (the map).
- [dpkg(1)](https://manpages.debian.org/trixie/dpkg/dpkg.1.en.html): `-L` lists the files a package installed (the map).
- [ssh(1)](https://man7.org/linux/man-pages/man1/ssh.1.html): logging in to and running commands on a remote machine over an encrypted connection (why a shell).
- [LPIC-1 objectives, version 5.0](https://www.lpi.org/our-certifications/exam-101-objectives/): exams 101-500 and 102-500 on one page; objectives 103.1–103.4, 103.7, 103.8, 104.6, 104.7 and 105.1 and what each covers (certifications); 102.4 "Use Debian package management" and 102.5 "Use RPM and YUM package management", the two families (distributions).
- [Red Hat EX200 RHCSA exam objectives](https://www.redhat.com/en/services/training/ex200-red-hat-certified-system-administrator-rhcsa-exam): RHEL 10, "Understand and use essential tools", RPM packages and SELinux modes, systemd timer units and targets on RHEL (certifications, distributions, kernel and userland).
- [Linux Foundation LFCS](https://training.linuxfoundation.org/certification/linux-foundation-certified-sysadmin-lfcs/): the five domains and their weights, "Essential Commands", distribution independence (certifications).
