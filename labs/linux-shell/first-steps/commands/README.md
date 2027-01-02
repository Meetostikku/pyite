# The shell: commands, help and the file tree

## Introduction

**What it is, and the problem.** Every host and router in PYITE's labs is driven from a terminal, by typing commands to a program called the shell. The shell reads the line you type, finds the program you named, runs it and waits for the next line. Until that loop makes sense, every command in the other labs is a magic phrase you copy without knowing what it does, or what to try when it fails. This lab starts it from the first command: typing commands, asking any command for help, and finding your way around the files.

**Where it came from.** The module's first lesson, `shell-primer`, tells the full story of Unix, Linux and the shell; here it is in brief. The ideas you type at in this lab come from Unix, which Ken Thompson and Dennis Ritchie began at Bell Laboratories in 1969 ([Ritchie, 1979](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html)). Their paper on Unix (1974, revised 1978) says the system was not built to meet anyone's requirements: Thompson, unhappy with the computers he had, set out to make a more comfortable place to write and run programs, and size limits pushed them toward small, economical designs ([Ritchie and Thompson, 1978](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/cacm.html)). Much of this lab's behavior traces back to those choices, and the lab says so where it does.

Linux itself is the kernel Linus Torvalds began in 1991 as a computer science student at the University of Helsinki, for his new personal computer; he announced it on 25 August 1991 in a Usenet newsgroup ([Wikipedia, History of Linux](https://en.wikipedia.org/wiki/History_of_Linux)).

**bash.** bash's name is a pun. The Bourne shell, written by Stephen Bourne, appeared in the Seventh Edition of Bell Labs' research Unix; bash, the Bourne-Again SHell, is the shell of the GNU operating system, largely compatible with it ([Bash Reference Manual §1.1](https://tiswww.case.edu/php/chet/bash/bashref.html)). Brian Fox of the Free Software Foundation wrote it, and Chet Ramey of Case Western Reserve University is named as its maintainer in the Bash Frequently Asked Questions (FAQ), which was written for Bash 5.3 ([Bash FAQ, A1](https://tiswww.case.edu/php/chet/bash/FAQ)).

**Where it's used today.** Linux runs on servers and also on routers: the FRRouting (FRR) router in this lab is a Linux machine running routing software, and so are the Nokia SR Linux routers in other labs. Beyond the labs, Android's developer documentation calls Android "an open source, Linux-based software stack" ([Android, Platform architecture](https://developer.android.com/guide/platform)).

**Where this lab fits.** This is the first hands-on lab of the module "Shell, files and text", and lab 1 of three in the series `shell-first-steps`. It makes the folder every later lab of the series writes its answers into. `shell-first-steps-files-and-pipes` comes next, with reading files, pipes and redirection, then `shell-first-steps-users-processes`, with users, permissions and processes. After the series, the reading `shell-reading-how-commands-run` explains what the shell did with each line you typed.

## Before you start

Nothing: this is where the course's hands-on part begins, and you need no Linux yet. This is lab 1 of a series of three. "Lab 2" below is the lab on reading files and pipes, shell-first-steps-files-and-pipes, and "lab 3" the one on users, permissions and processes, shell-first-steps-users-processes.

You need three parts of the PYITE interface:

- **Terminals.** Click a node in the topology to open its terminal, a window where you type commands. On `h1` and `h2` you type to bash, the program this lab introduces. On `r1` the terminal opens the router's own command line, `vtysh`, instead. A code block marked for `r1` with `bash` runs in `r1`'s Linux shell, not in `vtysh`.
- **Paste buttons.** Every code block has a **⇥ paste** button that types the block into the node it names. You still press Enter, so read the block first.
- **Show cards.** Some boxes here are animations, called show cards. **Simulate** steps through a drawing of something you can't watch directly; it is a picture, not your lab. **Live**, where a card has it, animates the real packets crossing a link.

## Scenario

Every lab in this course hands you a terminal on a Linux machine. This series teaches you enough Linux to use it with confidence. It runs on a tiny network: two Linux hosts, `h1` and `h2`, with a router, `r1`, between them. Everything already works.

In this first lab you type your first commands, ask a command for help, and find your way around the files. You also make the folder that every later lab in the series writes its answers into.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `h1` | Linux host (Alpine) | your machine for this series | `eth1` `192.168.1.10/24`, gateway `192.168.1.1`; `eth2` not used in this series |
| `r1` | FRRouting (FRR) router | joins the three networks | `eth1` `192.168.1.1/24`, `eth2` `192.168.2.1/24`, `eth3` `192.168.3.1/24`, `lo` `10.255.0.1/32` |
| `h2` | Linux host (Alpine) | a small server | `eth1` `192.168.2.10/24`, gateway `192.168.2.1` |

You don't need the addresses yet. `eth1`, `eth2` and `eth3` are network interfaces, the machine's network ports. A **gateway** is the router a host sends traffic to when the destination is on another network: `h1`'s gateway is `r1`.

### What's real here

`h1`, `h2` and `r1` are **containers**: small, separate Linux machines that share the core of the PYITE virtual machine's Linux, its kernel (Concepts), instead of each having their own. The commands, files and packets are real. A few things differ from a full Linux server, and this lab points them out where you meet them:

- The hosts run a deliberately tiny Linux, so a few commands are simpler versions (the Alpine fold in Concepts) and there are no manual pages (Part 2).
- Your terminal is already logged in as the administrator, root. A real server would have you log in as an ordinary user (lab 3).
- PYITE adds a few things of its own when the lab starts: the script `/pyite-init.sh`, the file `/etc/hosts`, and a hidden management network on `eth0` that it uses to reach each node. You will see them, and you can ignore them.

## Concepts for this lab

### What Linux is, and why network labs use it

Linux is an operating system (OS): the software that runs a computer's hardware and lets programs share it, like Windows or macOS. Its core is the **kernel**, the one program that owns the hardware, memory and network interfaces; every other program asks the kernel when it needs them.

The ideas you type at are older than Linux: they come from Unix, begun at Bell Laboratories in 1969. Linux itself is a kernel that Linus Torvalds began in 1991. The Introduction at the top of this lab tells both stories in brief.

Servers and routers are almost always driven by typing, and so is this lab. The module's primer (`shell-primer`) tells the longer story of the kernel, the shell and the file tree.

### The terminal and the shell

A **terminal** is the window you type into. The program inside it that reads what you type is the **shell**. The shell on `h1` is **bash** (the Bourne Again SHell), one of several shells and the one this lab uses. Its whole job is a loop: show a prompt, read one line, run it, show the result, show the prompt again.

```mermaid
flowchart LR
  P["prompt<br/>h1:/#"] --> T["you type<br/>a line"]
  T --> E["Enter:<br/>the shell runs it"]
  E --> O["output<br/>appears"]
  O --> P
```

That loop is as old as Unix. Ritchie summed it up in five steps: the shell reads a command line, creates a child process (a running program that another one started; Part 1), the child loads the command from its file, the shell waits for the child to exit, and the shell goes back to reading ([Ritchie, 1979](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html)). Part 1 watches those steps for one command.

The shell is an ordinary program, not part of the kernel, and Ritchie called that choice crucial to Unix's later development. Because it is just a program in a file, a system can offer several shells, and their paper already listed a command language selectable for each user among the system's features ([Ritchie and Thompson, 1978](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/cacm.html)). The cost is that the shell can do only what any program may do: anything that must change the shell itself has to be built into it (Part 1 shows which commands, and why).

### Reading the prompt

When you click `h1` in the topology, a terminal opens with a prompt like this:

```text
h1:/#
```

It packs three facts into a few characters:

| Part | Means |
|---|---|
| `h1` | the machine you are typing on (its host name) |
| `/` | the folder you are in right now (`/` is the top of the file tree; `~` means your home folder) |
| `#` | you are **root**, the all-powerful administrator. An ordinary user sees `$` instead. Lab 3 is about this. |

Read the prompt before you press Enter: it is how you avoid typing a command on the wrong machine.

The last character is not decoration. bash works it out each time it draws the prompt: its prompt code prints # when the shell's effective user ID is 0, root's number, and $ otherwise ([Bash Reference Manual §6.9](https://tiswww.case.edu/php/chet/bash/bashref.html)). So the # is the machine telling you that the kernel will skip almost every permission check for what you type next (lab 3).

### Commands, options and arguments

Every command line has the same shape, a little like a sentence. The **command** comes first: the program to run, the verb. Then come **options** that change how it behaves, and last the **arguments** that say what to work on. Spaces separate them; that is how the shell tells where one word ends.

The example below uses `ping`, which sends small test messages to another machine and reports the replies (Part 2):

```text
ping   -c 3   192.168.2.10
│      │      └── argument: what to ping
│      └── option -c with its value 3: stop after 3 replies
└── command: the program to run
```

Options usually start with one dash and one letter (`-c`), or two dashes and a word (`--help`). Several one-letter options can often be squeezed together: `ls -l -a` and `ls -la` mean the same thing (`ls` lists files; you meet it in Part 1). Some commands need no options or arguments at all.

These habits are written down. The Portable Operating System Interface (POSIX) standard gives guidelines for command syntax ([POSIX.1-2024, §12.2](https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap12.html)):

- each option is a single letter or digit after one dash;
- several options without values may be grouped behind one dash;
- options come before the other arguments, which POSIX calls operands;
- the first double dash on its own marks the end of the options.

That last rule is how you name a file whose name begins with a dash: after a lone double dash, everything is treated as a name, not an option. Two-dash word options, such as the double-dash help option, are outside those guidelines, which is one way the same option can work on one machine and fail on another (Part 2 meets one).

Linux is **case sensitive**: capital and small letters are different. `-c` and `-C` are different options of `ping`, and a file called `Hosts` is not `hosts`.

### The file tree

Linux keeps every file in one tree that starts at `/`, called the **root directory** (no relation to the root user). Folders are also called **directories**; the two words mean the same thing.

A **path** names a file by the folders you pass through to reach it, like a street address read from the country down. `/etc/hosts` is the file `hosts` in the folder `etc` in `/`. A path that starts with `/` is **absolute**: it means the same file wherever you are. A path without the leading `/` is **relative**: it starts from the folder you are in, so `answers/count-option`, typed while you are in `/root`, means `/root/answers/count-option`.

Why one tree, with each directory in exactly one parent? Ritchie and Thompson's paper gives two reasons: programs that walk a branch of the tree are simpler to write, and, more important, no part of the hierarchy can be cut off. With arbitrary links between directories it would be hard to tell when the last connection from the root to a directory had gone ([Ritchie and Thompson, 1978](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/cacm.html)).

```mermaid
flowchart TD
  R["/"] --> etc["etc/<br/>settings files"]
  R --> root["root/<br/>root's home"]
  R --> var["var/<br/>logs, data"]
  R --> proc["proc/<br/>live kernel info"]
  R --> usr["usr/<br/>programs"]
  etc --> hosts["hosts"]
  root --> ans["answers/<br/>(you make it)"]
  var --> log["log/"]
```

Which folder holds what is a convention, not a rule of the kernel, and the convention is what lets you find your way on a Linux machine you have never seen. It is written down as the Filesystem Hierarchy Standard (FHS). The Linux manual page hier(7) summarizes its version 3.0, from 2015: /etc holds configuration files local to the machine, and /proc is where the kernel's proc filesystem appears ([hier(7)](https://man7.org/linux/man-pages/man7/hier.7.html)).

A few folders you will meet again and again in this course (the primer's map lists the rest):

| Folder | What lives there | Example |
|---|---|---|
| `/etc` | settings files, as plain text | `/etc/hosts`, `/etc/resolv.conf` |
| `/root` | the root user's home folder (`~` when you are root) | `/root/answers` |
| `/var/log` | log files that grow as programs run | `/var/log/pinger.log` (lab 2) |
| `/proc` | not real files: live numbers from the Linux kernel | `/proc/net/route` (lab 2) |
| `/usr/bin`, `/bin`, `/sbin` | the programs themselves | `/bin/ping` |

<details class="deeper"><summary>Going deeper: Alpine, BusyBox and why commands differ between Linux machines</summary>

"Linux" strictly names only the **kernel**, the core program that owns the hardware, memory and
network interfaces. Everything you type at is a separate program, and different Linux
**distributions** ship different versions of them. The lab hosts run **Alpine Linux**, a
distribution built to be tiny (a few megabytes), which is why containers use it.

Alpine gets its small size from **BusyBox**: one program that contains simplified versions of
about three hundred commands. On `h1`, `/bin/ls`, `/bin/cp` and `/bin/mkdir` are all links to the
same `/bin/busybox` file, which looks at the name it was started under to decide which command to
be. Larger distributions such as Debian, Ubuntu or Red Hat use the fuller versions from the `coreutils` package
instead, which have more options and slightly different output and error messages. That's why
`mkdir` on `h1` says `can't create directory`, while on Ubuntu it says `cannot create directory`.

BusyBox began as a small tool for an installer. Bruce Perens created it in 1995 as a utility for the Debian bootloader, and declared it complete in 1996 ([Landley, BusyBox forensic analysis](https://busybox.net/~landley/forensics.txt)). Its project page states the trade-off plainly: it was written for small size and limited resources, its tools generally have fewer options than their full-featured counterparts from GNU (GNU's Not Unix), and the options it does have behave very much like theirs ([BusyBox: About](https://busybox.net/about.html)). Alpine builds on that, together with the small musl C library; its project page says a container needs no more than 8 MB ([Alpine Linux: About](https://alpinelinux.org/about/)).

The habit to take away: when a command's options or output look different from a web page,
check which implementation you're on before assuming you typed it wrong. The help text from the
command itself (Part 2) is always right for the machine in front of you.

</details>

## Part 1 — Your first commands

### The idea

A computer you reach through a terminal gives you no windows or icons to look at. So your first job on any machine is to ask it simple questions: who am I, where am I, what is here. Three tiny commands answer them, and engineers type them so often their fingers do it on their own.

Before you type, see what happens to one command line, `ls /` (list what is in the folder `/`). bash itself doesn't know what `ls` is. Most commands are separate program files on disk. bash keeps a list of folders to look in, called `PATH`, and searches them in order for a file named `ls`. When it finds one, it asks the kernel to run it. A program while it runs is called a **process**.

```show
title: "How the shell runs ls /"
text: "Simulated: what happens inside h1 between pressing Enter and seeing the output. Every arrow passes through the kernel, because only the kernel can start programs or reach the screen."
simplifies: "The terminal, bash, the kernel and ls are all inside h1; the many small requests bash and ls make to the kernel are drawn as one arrow each."
stage:
  nodes:
    you: {at: [60, 60], icon: "🖥", label: "your terminal"}
    kernel: {at: [300, 60], icon: "🧠", label: kernel}
    bash: {at: [300, 230], icon: "🐚", label: bash}
    ls: {at: [540, 60], icon: "⚙", label: "/bin/ls process"}
  links: [you-kernel, kernel-bash, kernel-ls]
tables:
  "h1: searching PATH for ls":
    columns: [folder, "ls here?"]
    rows: []
simulate:
  - caption: "You type ls / and press Enter. The line reaches bash, which splits it at the space into two words: the command ls and one argument, /."
    send: [{path: [you, kernel, bash], label: "ls / ⏎", color: "#e8590c"}]
  - caption: "bash looks through each folder in PATH, in order, for a file called ls. The first four folders don't have one."
    tables: {"h1: searching PATH for ls": {set: [["/usr/local/sbin", "no"], ["/usr/local/bin", "no"], ["/usr/sbin", "no"], ["/usr/bin", "no"]]}}
  - caption: "It finds /bin/ls in the sixth folder and stops looking. Had no folder held ls, bash would print \"command not found\"."
    tables: {"h1: searching PATH for ls": {set: [["/sbin", "no"], ["/bin", "yes: /bin/ls"]]}}
  - caption: "bash asks the kernel to start /bin/ls as a new process, handing it / as its argument. bash then waits for it to finish."
    send: [{path: [bash, kernel, ls], label: "start /bin/ls /", color: "#1c7ed6"}]
  - caption: "ls asks the kernel what is in /, writes the names to your terminal and exits."
    send: [{path: [ls, kernel, you], label: "bin dev etc …", color: "#c2255c"}]
  - caption: "bash sees ls has finished and prints the prompt h1:/# again. That is the whole loop from the diagram in Concepts: prompt, your line, run it, output, prompt."
    send: [{path: [bash, kernel, you], label: "h1:/#", color: "#2b8a3e"}]
```

Why a list of folders, rather than one place for every program? The first Unix shell did look in just one place, /bin, giving up the search list of the older Multics system it learned from. Then, in the Third Edition, an early release of Bell Labs' research Unix, /bin outgrew the small (256K), fast fixed-head drive it lived on. "Thus was /usr/bin born", and the search list came back ([McIlroy, A Research UNIX Reader](https://mcilroy.cs.dartmouth.edu/reader.pdf)). The cost of a list is that order matters. If two folders hold a program with the same name, the earlier folder wins, and the other copy is never run.

A few commands, such as `cd` (below), are built into bash itself instead of being separate files.

That rule was learned the hard way, when early Unix gained the call that lets one process start another and the change-directory command stopped working ([Ritchie, 1979](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html)); `shell-primer` tells the story. The Bash manual still names cd among the builtins that cannot live outside the shell, because they change the shell itself ([Bash Reference Manual §1.2](https://tiswww.case.edu/php/chet/bash/bashref.html)).

<details class="deeper"><summary>Going deeper: what bash really does with a command line</summary>

You can ask bash about the search yourself:

| You type | It shows |
|---|---|
| `echo $PATH` | the list of folders, separated by `:`. `echo` prints its arguments, and `$PATH` stands for the value of `PATH`. |
| `type ls` | where bash found `ls` |
| `which ping` | where the program `ping` lives |
| `type cd` | `cd is a shell builtin`: `cd` has to be part of bash, because a separate program could not change the shell's own folder |

The card shows the `PATH` search; the whole sequence has a few more steps, and each one explains a
behavior you will meet.

1. **Read and split.** bash reads the line and splits it into words on spaces. Quotes stop the
   split: `echo "a   b"` passes one word with the spaces kept.
2. **Expand.** bash replaces `$NAME` with the variable's value, `~` with your home folder, and
   patterns like `*.log` with the matching file names, *before* the command runs. The command
   never sees `*.log`, only the list of names (`basics-linux-scripting` uses this).
3. **Find the command,** in this order: an **alias** (a short name you defined), a **function**,
   a **builtin** (part of bash itself, like `cd`, `echo` or `type`), and only then a program file
   found by searching `PATH`. bash remembers where it found each program, so the second `ls` skips
   the search.
4. **Start a process.** For a program file, bash makes a copy of itself (the kernel call is
   `fork`) and the copy replaces itself with the program (`exec`), passing the words as
   arguments. bash waits for it to finish.
5. **Collect the exit status.** Every program ends with a number: `0` for success, anything else
   for a failure. bash stores it in `$?`; `echo $?` right after the failed `mkdir` prints `1`.
   Scripts (`basics-linux-scripting`) branch on this number.

Why two calls, one to copy the shell and one to load the program, instead of a single "run this"
call? Ritchie's answer is candid. The split was not unique to Unix, but he thought it existed there
mainly because the copying call was easy to add to what the system already had: on the PDP-7 it took
27 lines of assembly code, and process control in its modern form was designed and built in a couple
of days ([Ritchie, 1979](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html)). A single
combined call would have been much more complicated to write then.

Zero for success looks backwards until you read the Bash manual's reason: there is one well-defined
way to succeed and many ways to fail, so success gets the one value and failures get the rest. bash
uses a few itself: 127 when a command is not found, 126 when it is found but can't be run, and 128
plus the signal number when a signal ended it ([Bash Reference Manual §3.7.5](https://tiswww.case.edu/php/chet/bash/bashref.html)).
So a script that sees 127 knows to suspect a typo or a missing program, not a program that ran and failed.

</details>

### See it

Open `h1`'s terminal and type these one at a time, pressing Enter after each:

```bash on:h1
hostname
whoami
pwd
```

```text
h1
root
/
```

Each command answers one question, and none needs an option or an argument:

| Command | Question it answers | Output on `h1` |
|---|---|---|
| `hostname` | which machine am I on? | `h1` |
| `whoami` | which user am I? | `root` |
| `pwd` (print working directory) | which folder am I in? | `/` |

They match the prompt `h1:/#`: machine `h1`, folder `/`, and the `#` of the root user. The folder you are in is called your **working directory**.

Now list what is in `/`:

```bash on:h1
ls /
```

```text
bin
dev
etc
home
lib
media
mnt
opt
proc
pyite-init.sh
root
run
sbin
srv
sys
tmp
usr
var
```

`ls` (list) with the argument `/` shows what is in the folder `/`: the top folders of the tree drawn in Concepts. Your terminal may set the names side by side in columns to save space; the names are the same. One name is not a folder: `pyite-init.sh` is not standard Linux. It is the small script PYITE ran when the lab started, to give `h1` its addresses. You will read it in `basics-linux-scripting`.

### Moving around

`cd` (change directory) moves you to the folder you give as its argument. Two short forms save typing:

| You type | Goes to |
|---|---|
| `cd ..` | the folder above this one, its **parent** |
| `cd` | your home folder |

The block below moves three times and runs `pwd` after each move. `cd` prints nothing, so the three lines of output are the three `pwd`s:

```bash on:h1
cd /etc
pwd
cd ..
pwd
cd
pwd
```

```text
/etc
/
/root
```

Watch the prompt change as you go: `h1:/etc#`, then `h1:/#`, then `h1:~#`.

The two dots are not a special rule of cd. Every directory holds two entries of its own: a single dot, which names the directory itself, and two dots, which name its parent. Ritchie and Thompson's Unix paper describes both ([Ritchie and Thompson, 1978](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/cacm.html)). So cd with two dots simply goes into the entry called "..", and a relative path can climb as well as descend: from /etc, the path two dots, slash, root leads to /root.

```show
title: "cd moves you around the tree"
text: "Step through the three moves in the block above: where you land, and the prompt that shows it."
simplifies: "Only the folders these moves pass through are drawn; / holds many more (ls / above)."
scene:
  type: tree
  from: "shell-first-steps-commands, pwd and the prompt on h1"
  nodes:
    - {id: top, label: "/"}
    - {id: etc, parent: top, label: "etc/ (settings)"}
    - {id: hosts, parent: etc, label: hosts}
    - {id: root, parent: top, label: "root/ (root's home)"}
start: {mark: {top: {text: "here: h1:/#", tone: info}}}
simulate:
  - caption: "cd /etc: a path starting with / is read from the root of the tree, so you land in /etc wherever you were. pwd prints /etc."
    mark: {top: null, etc: {text: "here: h1:/etc#", tone: info}}
  - caption: "cd ..: two dots mean the folder above this one. /etc's parent is /, and pwd prints /."
    mark: {etc: null, top: {text: "here: h1:/#", tone: info}}
  - caption: "cd with nothing after it takes you home. Root's home is /root, which the prompt shortens to ~. Task 1 makes the answers folder here."
    mark: {top: null, root: {text: "here: h1:~#", tone: ok}}
```

**Predict.** The option `-l` makes `ls` print a long listing, with facts about each file. In `ls -l /etc/hosts`, which part do you think is the size of the file, and which is the date it last changed?

```bash on:h1
ls -l /etc/hosts
```

```text
-rw-r--r--    1 root     root           210 Dec  7 03:40 /etc/hosts
```

Read it left to right:

| Field | Means |
|---|---|
| `-rw-r--r--` | the file's type (`-` is an ordinary file) and who may read and write it, its permissions (lab 3) |
| `1` | the number of names, or links, the file has (the files fold in Part 3) |
| `root` `root` | the user who owns it, then its group |
| `210` | its size in bytes |
| `Dec  7 03:40` | when it last changed |
| `/etc/hosts` | its name |

Your date will differ. PYITE writes this file each time the lab starts, with the lab addresses of the three machines.

### Two keys that save hours

- **Tab** completes what you are typing. Type `cd /et` and press Tab: the shell fills in `/etc/`. Press Tab twice when there is more than one match and it lists them. It also stops typos, because it only completes names that exist.
- **Up arrow** brings back your last command, and pressing it again goes further back. `history` lists everything you typed in this terminal, numbered.

Both keys come from Readline, the line-editing library bash uses. Its default editing keys resemble those of the Emacs editor, and a vi-style set is available ([Bash Reference Manual §8.3](https://tiswww.case.edu/php/chet/bash/bashref.html)). The history doesn't vanish when you close the terminal: bash saves it in a file, by default dot-bash_history in your home folder. That is a convenience and a record at once (Security lens).

### Make the answers folder

Every later lab in this series asks you to find something and write it into a file under `/root/answers` on `h1`. The **Checks** panel reads it there to see whether you got it right. Make that folder now. `mkdir` (make directory) does it; its one argument is the path of the new folder.

**Task 1.** Make the folder `/root/answers` on `h1`, then list `/root` to see it.

```bash on:h1
mkdir /root/answers
ls -l /root
```

```text
total 4
drwxr-xr-x    2 root     root          4096 Dec  7 03:40 answers
```

The first line, `total`, adds up the disk space the listed files take, counted in blocks; you can ignore it. Then comes one line per item, in the same order as before. The `d` at the start of `drwxr-xr-x` marks a directory. (For a folder, the link count works a little differently; ignore it for now.)

If you are curious, the 2 counts two names for the same folder: the entry answers in /root, and the single-dot entry inside the folder that names itself. A count is simply how many directory entries point at the item ([Ritchie and Thompson, 1978](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/cacm.html)).

On Linux, the mkdir system call, the request to the kernel behind the command, checks that you are allowed to make the folder. It refuses when you may not write to the parent folder ([mkdir(2)](https://man7.org/linux/man-pages/man2/mkdir.2.html)).

Run the same `mkdir` a second time and it refuses. This is how most Linux commands report a problem: one line naming the command and what went wrong.

```text
mkdir: can't create directory '/root/answers': File exists
```

### What happened

The shell split your line on spaces, found a program called `mkdir`, and ran it with one argument, `/root/answers`. `mkdir` asked the kernel to make a folder, and the kernel did, because you are root and root may write anywhere. Nothing printed, and that is normal: Linux commands are quiet when they succeed and speak only when something is wrong. That is why `ls` afterwards is worth typing: it shows you the change.

The second mkdir shows the other half of the habit. It failed, said why in one line, and, though you can't see it, ended with a nonzero exit status (the bash fold above). People read the message; scripts read the number.

```quiz
question: "You type ls / and press Enter. How does bash find the ls program?"
choices:
  - text: "It searches the folders listed in PATH, in order, for a file called ls"
    correct: true
    why: "It found /bin/ls. If no folder in PATH has it, bash prints 'command not found'."
  - text: "ls is built into bash, like cd"
    why: "type ls shows it's a file, /bin/ls. cd is built in because it must change the shell's own folder."
  - text: "It looks in the current folder first"
    why: "Linux doesn't search the current folder unless PATH includes it; you'd type ./name to run a file there."
```

```quiz
question: "In ls -l /etc/hosts, which part is the file's size?"
choices:
  - text: "The number just before the date (210 in the sample above)"
    correct: true
    why: "Left to right: type and permissions, links, owner, group, size in bytes, date, name."
  - text: "1, the number after the permissions"
    why: "That's the number of links to the file, not its size."
  - text: "rw-r--r--"
    why: "Those are the permissions: who may read and write it."
```

<details class="deeper"><summary>Going deeper: where path names, the tree's layout and mkdir came from</summary>

**Path names.** Paths were not there at the start. On the first Unix every file name was a simple name looked up in the current directory, links between directories stood in for paths, and subdirectories were so awkward that nobody used them; directories could not even be made while the system ran. Path names arrived with the move to the PDP-11, which Ritchie called a considerable advance in notation ([Ritchie, 1979](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html)).

**The Filesystem Hierarchy Standard.** The FHS began as the Filesystem Standard in 1994 and drew on older Unix descriptions of the tree, among them the Seventh Edition's from 1979 ([Wikipedia, Filesystem Hierarchy Standard](https://en.wikipedia.org/wiki/Filesystem_Hierarchy_Standard)).

**mkdir.** Making a folder was once a privileged act. On the Unix that Ritchie and Thompson describe, only the super-user, root, could call the system's create-a-directory entry, so the mkdir command belonged to root and carried the set-user-ID mark (lab 3): it checked that you were allowed to make the folder, then made it with root's power and added the dot entries itself ([Ritchie and Thompson, 1978](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/cacm.html)).

</details>

## Part 2 — Asking a command for help

### The idea

Nobody remembers every option of every command. Engineers look them up all the time, and the fastest place to look is the command itself: most commands print a summary of their options when you ask. The tools you will use in this course (`ping`, `ip`, `ss`, `tcpdump`, `socat`, `curl`) all do.

### How to ask

There are three common ways, and you try them in this order:

| Try | Example | Notes |
|---|---|---|
| `--help` | `curl --help` | the most common |
| `-h` | `ping -h` | some programs use the short form |
| `help` as a word | `ip help`, `ip route help` | the `ip` command does this |

Full Linux systems also have **manual pages**, read with `man ping`. The lab hosts are kept small and have no manual pages installed, so use the help text here, and use `man` (or the web pages under **Reference**) on your own Linux machine.

Not every program accepts `--help`. `ping` on `h1` does not, and says so, then prints its help anyway. (`ping` sends a test message to another machine and waits for the reply; you run it at the end of this Part.)

```bash on:h1
ping --help
```

```text
ping: unrecognized option: -

Usage
  ping [options] <destination>

Options:
  <destination>      DNS name or IP address
  -a                 use audible ping
  -A                 use adaptive ping
```

Read it from the top:

| Line | Means |
|---|---|
| `ping: unrecognized option: -` | the complaint: `ping` doesn't know `--help`. It prints its help anyway, which is common. |
| `ping [options] <destination>` | the shape of the command: `ping`, then options, then a destination. `[ ]` marks something optional; `<destination>` is a placeholder you fill in. |
| `-a`, `-A`, … | one option per line, with what it does on the right. `-a` and `-A` differ: Linux is case sensitive. |

Only the first lines are shown here. The help is long, so it scrolls past. Lab 2 shows you how to page through long output and search it; for now, scroll back in the terminal.

`ip` is the command that shows and changes a Linux machine's network settings; later labs use it all the time. It takes the word `help` instead of an option, and the word works one level down too. Here `route` picks the part of `ip` that handles routes, and `help` asks about it:

```bash on:h1
ip route help
```

```text
Usage: ip route { list | flush } SELECTOR
       ip route save SELECTOR
       ip route restore
       ip route showdump
       ip route get [ ROUTE_GET_FLAGS ] [ to ] ADDRESS
```

Help text has its own small notation. You never type these marks; they tell you what you may type:

| Mark | Means | In the example |
|---|---|---|
| `[ ]` | optional | `[ to ]`: you may leave out the word `to` |
| `{ a \| b }` | pick exactly one | `{ list \| flush }`: type `list` or `flush` |
| CAPITALS | something you fill in | `ADDRESS`: an address such as `192.168.2.10` |

The marks are a shared convention, not one tool's whim. The POSIX standard uses the same notation in its own command synopses, the one-line summaries of a command's shape: square brackets around what may be left out, a vertical bar between alternatives that exclude each other, and angle brackets around a parameter you replace with a real value. It also says outright that you never type the brackets or the bar themselves ([POSIX.1-2024, §12.1](https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap12.html)). Once you can read one synopsis, you can read them all.

```show
title: "Reading the help text"
text: "Step through the two help texts above, and the marks that tell you what you may type."
simplifies: "Only the first lines of each help text; the rest scrolls past in your terminal."
scene: {type: terminal, host: "root@h1: /", prompt: "#", from: "shell-first-steps-commands, BusyBox ping and iproute2 ip on h1"}
simulate:
  - caption: "ping on h1 doesn't know --help. It complains, then prints its help anyway. The usage line is the command's shape: [options] in square brackets may be left out; <destination> in angle brackets you fill in."
    run:
      cmd: ping --help
      out: |
        ping: unrecognized option: -

        Usage
          ping [options] <destination>
      hl: {"ping: unrecognized option: -": warn, "[options]": info}
  - caption: "Then one option per line, with what it does on the right. -a and -A are different options: Linux is case sensitive."
    run:
      cmd: ""
      out: |
        Options:
          <destination>      DNS name or IP address
          -a                 use audible ping
          -A                 use adaptive ping
      hl: {"use adaptive ping": info}
  - caption: "ip takes the word help instead of an option. { list | flush } in curly braces means: type exactly one of the two words."
    run:
      cmd: ip route help
      out: "Usage: ip route { list | flush } SELECTOR"
      hl: {"{ list | flush }": info}
  - caption: "Words in capitals, such as SELECTOR, are things you fill in yourself."
    run:
      cmd: ""
      out: "       ip route save SELECTOR\n       ip route restore\n       ip route showdump"
      hl: {"SELECTOR": warn}
  - caption: "[ to ] is optional: you may leave out the word to. ADDRESS is an address you fill in, such as 192.168.2.10."
    run:
      cmd: ""
      out: "       ip route get [ ROUTE_GET_FLAGS ] [ to ] ADDRESS"
      hl: {"[ to ]": info, "ADDRESS": warn}
```

**Predict.** By default `ping` on Linux never stops: it sends one message a second until you press **Ctrl+C**. You want it to stop by itself after a few. What word would you look for in `ping`'s help to find the option that does that?

**Task 2.** Find `ping`'s option that sets how many packets to send, and write it, with its dash, into `/root/answers/count-option`.

Writing a short answer into a file takes one command line:

| Part | Does |
|---|---|
| `echo YOUR-ANSWER` | `echo` prints whatever you give it as arguments |
| `>` | sends that output into a file instead of the screen (lab 2 explains `>` properly) |
| `/root/answers/count-option` | the file to write; `>` creates it if it isn't there yet |
| `cat /root/answers/count-option` | the second line prints what the file now holds, so you can check it |

```bash on:h1
echo YOUR-ANSWER > /root/answers/count-option
cat /root/answers/count-option
```

Replace `YOUR-ANSWER` with the option before you press Enter. If you got it wrong, run `echo` again: `>` replaces what was there.

Now run a `ping` without that option, to see why it matters. Its one argument is `h2`'s address:

```bash on:h1
ping 192.168.2.10
```

`ping` sends an Internet Control Message Protocol (ICMP) **echo request** to `h2`, and `h2` sends back an **echo reply**. `ping` prints one line per reply, the same format you'll see in lab 2's log, for example `64 bytes from 192.168.2.10: icmp_seq=1 ttl=63 time=0.053 ms`:

| Field | Means |
|---|---|
| `64 bytes from 192.168.2.10` | the size of the reply's ICMP message, and who sent it |
| `icmp_seq=1` | the sequence number: 1 for the first request, 2 for the next, and so on |
| `ttl=63` | the Time to Live (TTL) left when the reply arrived. Each router lowers it by one; `h2` set 64 and `r1` passed the reply on. |
| `time=0.053 ms` | the round trip, in milliseconds: from request sent to reply received. Yours will differ. |

The ICMP specification, Request for Comments (RFC) 792, defines both messages. The request has type 8 and the reply type 0, and the request carries an identifier and a sequence number that the sender may use to match replies to requests ([RFC 792](https://www.rfc-editor.org/rfc/rfc792.html)). In this lesson's output the sequence number appears as icmp_seq, and a gap in it is how you spot a lost reply.

A new line appears every second, and it never stops by itself. Press **Ctrl+C** to stop it: `ping` prints a short summary of the packets sent, received and lost, and you get the prompt back.

One second is ping's default wait between requests, and with no count it has no reason to stop ([ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html)). Ctrl+C is not a key ping reads. The terminal driver catches that character and turns it into an interrupt signal, SIGINT, sent to the running program instead of passed on as input. (A signal is a small message that the kernel delivers to a program; lab 3 explains them.) See [termios(3)](https://man7.org/linux/man-pages/man3/termios.3.html). That is why it works on almost any program that runs forever, whether or not the program is reading the keyboard.

Step through what that never-ending ping does on the network, and what Ctrl+C changes:

```show
title: "ping without -c, until Ctrl+C"
text: "Live mode animates your real pings on the h1–r1 link: run ping 192.168.2.10 and watch one request and one reply a second, until you press Ctrl+C."
simplifies: "Simulate slows each second down to a step; r1 also lowers the request's TTL on the way to h2, which isn't shown."
live: {link: "h1:eth1", filter: "icmp or icmp6", match: "request|reply", label: "ping", color: "#e8590c"}
simulate:
  - caption: "You run ping 192.168.2.10 with no -c. h1 sends an ICMP echo request out of eth1 to its gateway r1, which forwards it out of eth2 to h2."
    send:
      - path: [h1, r1, h2]
        label: "echo request · seq 1"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, Seq: 1, TTL: 64}
        tag: [Seq, Destination IP]
  - caption: "h2 answers with an echo reply. ping prints one line for it: the sequence number, the TTL left on arrival and the round-trip time."
    send:
      - path: [h2, r1, h1]
        label: "echo reply · seq 1"
        color: "#c2255c"
        pdu: {proto: ICMP Echo Reply, Source IP: 192.168.2.10, Destination IP: 192.168.1.10, Seq: 1, TTL on arrival: 63}
        tag: [Seq, TTL on arrival]
  - caption: "One second later ping sends seq 2 and another reply comes back. Without -c nothing tells ping to stop, so it carries on, one request a second."
    send:
      - path: [h1, r1, h2]
        label: "echo request · seq 2"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, Seq: 2, TTL: 64}
        new: [Seq]
        tag: [Seq]
      - path: [h2, r1, h1]
        label: "echo reply · seq 2"
        color: "#c2255c"
        at: 1.6
        pdu: {proto: ICMP Echo Reply, Source IP: 192.168.2.10, Destination IP: 192.168.1.10, Seq: 2, TTL on arrival: 63}
        new: [Seq]
        tag: [Seq]
  - caption: "You press Ctrl+C. ping stops, prints a summary of packets sent, received and lost, and gives you the prompt back. No more requests leave h1."
    ports: {h1:eth1: {text: "ping stopped", tone: muted}}
```

### What happened

Help text is part of the program, written by the people who made it, so it always matches the version you have, unlike a web page you found. Searching the help for the word *count* finds the answer: `ping`'s help lists `-c <count>` with "stop after <count> replies". **Ctrl+C** sends the running program a "stop now" signal (lab 3), which is how you get your prompt back from anything that runs forever.

```quiz
question: "ping 192.168.2.10 on h1 keeps going forever. What's the right fix next time?"
choices:
  - text: "Look in ping's own help for an option that sets a count (on h1 it's -c), and add it with a number"
    correct: true
    why: "Help text ships with the program, so it matches the version you have. ping -c 3 stops after three replies."
  - text: "Close the terminal"
    why: "That works but loses your session. Ctrl+C stops it; -c stops it by itself."
  - text: "Use ping --help, which stops after the help"
    why: "On h1, ping doesn't accept --help; it complains and prints its help. It doesn't change how ping runs later."
```

```quiz
question: "In ip route help, what does { list | flush } mean?"
choices:
  - text: "Pick exactly one of the words list or flush"
    correct: true
    why: "Braces with bars mean a choice; square brackets mean optional; capitals are things you fill in."
  - text: "Both words are optional"
    why: "Optional parts are in square brackets [ ]."
  - text: "Type the braces and the bar as shown"
    why: "They're notation for the reader, not part of the command."
```

<details class="deeper"><summary>Going deeper: where man pages and ping came from</summary>

**Manual pages.** Manual pages are almost as old as Unix, and they solved a people problem. Doug McIlroy was one of the small Bell Labs group in at the beginning of Unix ([Ritchie, 1979](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html)). He recalls that in the system's first two years you learned it by working beside its authors, and as the facts piled up they could only take on so many apprentices, so a manual became a necessity. Ritchie wrote the first man page in a terse, alphabetical format that, McIlroy wrote, has stood the test of time.

Each page first carried its author's name, so that questions went straight to the person who knew. The format made keeping the manual accurate easy, and each page's note on known bugs reminded everyone what still needed work. The cost, McIlroy adds, fell on beginners, who didn't know which facts to look for ([McIlroy, A Research UNIX Reader](https://mcilroy.cs.dartmouth.edu/reader.pdf)). Help text is the quick version of the same idea.

**ping.** The echo messages are older than Linux too: Jon Postel's ICMP specification, RFC 792, dates from September 1981 ([RFC 792](https://www.rfc-editor.org/rfc/rfc792.html)). The ping command itself first appeared in 4.3BSD; the Linux iputils version is its descendant ([ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html)).

</details>

## Part 3 — Copying, moving and removing files

### The idea

Before you change a settings file, you keep a copy of it, so you can put it back if the change goes wrong. That habit has saved more networks than any monitoring tool. The commands are short:

| Command | Does | Example |
|---|---|---|
| `cp SOURCE DEST` | copy a file | `cp /etc/hosts /root/hosts.bak` |
| `mv SOURCE DEST` | move or rename | `mv notes.txt old-notes.txt` |
| `rm FILE` | remove a file, for good | `rm old-notes.txt` |
| `touch FILE` | make an empty file | `touch /root/answers/test` |

`SOURCE`, `DEST` and `FILE` are in capitals because they are placeholders, as in help text. The order is always the same: what you have first, where it goes second. `rm` has no wastebasket: a removed file is gone. Type it slowly, and never with a path you have not read twice.

cp and mv take one pair of names on purpose. Early versions took whole lists of pairs, and mistyped lists overwrote files people needed (Going deeper, at the end of this Part).

```mermaid
flowchart LR
  A["/etc/hosts"] -- "cp /etc/hosts /root/answers/hosts.copy" --> B["/root/answers/hosts.copy"]
```

**Predict.** After `cp`, will `ls -l` show the same size for both files? Will it show the same time?

**Task 3.** Copy `/etc/hosts` into the answers folder as `hosts.copy`, then list the folder:

```bash on:h1
cp /etc/hosts /root/answers/hosts.copy
ls -l /root/answers
```

```text
total 8
-rw-r--r--    1 root     root             3 Dec  7 03:40 count-option
-rw-r--r--    1 root     root           210 Dec  7 03:40 hosts.copy
```

In the listing, `total 8` is again the disk space in blocks. Each file has its own line, with its size before the date.

```show
title: "Building the answers folder"
text: "Step through what Tasks 1 to 3 add to /root on h1."
simplifies: "Only /root and the one file copied into it are drawn; the sizes are the ones ls -l printed."
scene:
  type: tree
  from: "shell-first-steps-commands, ls -l /root/answers on h1"
  nodes:
    - {id: top, label: "/"}
    - {id: etc, parent: top, label: "etc/ (settings)"}
    - {id: hosts, parent: etc, label: hosts}
    - {id: root, parent: top, label: "root/ (root's home)"}
    - {id: answers, parent: root, label: "answers/", hidden: true}
    - {id: count, parent: answers, label: count-option, hidden: true}
    - {id: copy, parent: answers, label: hosts.copy, hidden: true}
start: {mark: {hosts: {text: "210 bytes", tone: muted}}}
simulate:
  - caption: "Task 1. mkdir /root/answers makes an empty folder in root's home. ls -l /root shows it with a d for directory."
    add: [answers]
    mark: {answers: {text: "mkdir", tone: ok}}
  - caption: "Task 2. echo with > creates count-option and writes your answer into it: two bytes for -c and one for the line ending."
    add: [count]
    mark: {answers: null, count: {text: "3 bytes, echo >", tone: ok}}
  - caption: "Task 3. cp reads /etc/hosts and writes the same 210 bytes into a new file, hosts.copy, with a new time. The Checks panel reads both files."
    add: [copy]
    mark: {count: null, copy: {text: "210 bytes, cp", tone: ok}, hosts: {text: "210 bytes", tone: info}}
```

### What happened

The copy has the same size, 210 bytes, because it holds the same bytes, but a new time: `cp` made a new file now, and `ls -l` shows when that file last changed. `count-option` is 3 bytes: two for `-c` and one for the invisible "end of line" character that `echo` adds. 

<details class="deeper"><summary>Going deeper: names, files and links, or why rm is really "unlink"</summary>

A Linux file has two parts. The **inode** holds the data and the facts about it (size, owner,
permissions, times). The **name** in a folder is just a pointer to an inode. The `1` in
`ls -l`'s second column counts how many names point at that inode, its **link count**.

- `cp` makes a new inode with a copy of the data: two independent files.
- `mv` within one disk only changes the name; the inode, its data and its times stay the same,
  which is why a moved file keeps its old date.
- `ln FILE NAME` adds a second name for the same inode (a **hard link**); the link count goes to 2,
  and changing the file through either name changes both.
- `ln -s FILE NAME` makes a **symbolic link**: a tiny file that holds a path. `ls -l` shows it
  with an arrow, and it breaks if the target moves. `/bin/ls` on `h1` is one, pointing at BusyBox.
- `rm` removes a name. The data is only freed when the last name is gone *and* no running
  program still has the file open. That's why deleting a huge log that a program is still
  writing frees no disk space until the program is restarted.

To keep the original date on a copy, `cp -p` preserves the times, owner and permissions, which is
useful for a backup you want to compare later.

This split between names and files is old. Ritchie and Thompson's paper says all links to a
file have equal status: a file doesn't live in any one directory, and a directory entry is only a
name and a pointer. Removing a file meant lowering the inode's link count and erasing the entry; only
when the count reached zero were the disk blocks freed ([Ritchie and Thompson, 1978](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/cacm.html)).
Linux adds the open-file rule: if the last name goes while a process still has the file open, the
file lives on until the last open descriptor, a program's handle on the open file, is closed ([unlink(2)](https://man7.org/linux/man-pages/man2/unlink.2.html)).
Hard links to directories are not allowed, for the reason in Concepts: they would break the tree.

</details>

> **Think about it:** Tab completion only completes names that exist. Why does that make it a safety tool as well as a typing shortcut, especially with `rm`?

```quiz
question: "After cp /etc/hosts /root/answers/hosts.copy, ls -l shows the same size but a newer time for the copy. Why?"
choices:
  - text: "cp wrote a new file just now with the same bytes, and ls -l shows when each file last changed"
    correct: true
    why: "Same content, same size; a new file has its own time."
  - text: "cp compresses the copy"
    why: "cp copies byte for byte; that's why the size is identical."
  - text: "The copy is a link to the original"
    why: "A copy is a separate file. Changing one doesn't change the other."
```

```quiz
question: "You typed rm on the wrong file. How do you get it back on these lab hosts?"
choices:
  - text: "You can't: rm has no wastebasket, so copy settings files before you change them"
    correct: true
    why: "That's why the habit of cp file file.bak first matters."
  - text: "From the trash folder in /root"
    why: "Command-line rm doesn't use a trash folder; the file is gone."
  - text: "With the Up arrow, which undoes the last command"
    why: "Up only recalls your last command line; it undoes nothing."
```

<details class="deeper"><summary>Going deeper: why cp and mv take one pair of names</summary>

**cp and mv.** The one-pair shape is itself a lesson from the 1970s. McIlroy recalls that cp and mv first took whole lists of from-to pairs, which the shell's star could not generate, and that mistyped lists all too often clobbered precious files. Both were cut back to a single pair in the Second Edition, and mv gained the ability to move files into a named directory instead; by the Third Edition both had converged to their present forms ([McIlroy, A Research UNIX Reader](https://mcilroy.cs.dartmouth.edu/reader.pdf)). A design that makes the common mistake harder was worth losing a little power for.

</details>

## Summary

- The shell is an ordinary program that runs a loop: show a prompt, read a line, run it, show the prompt again. On these hosts it is bash.
- The prompt says which machine you are on, which folder you are in, and whether you are root. Read it before you press Enter.
- A command line is a command, then options, then arguments, separated by spaces. Linux tells capital and small letters apart.
- bash finds most commands by searching the folders in `PATH`, in order. A few, such as cd, are built into bash because they must change the shell itself.
- All files sit in one tree that starts at /. An absolute path starts with /, and a relative one starts from your working directory.
- A command's own help text matches the version in front of you. You used it to find the ping option that sets a count, and Ctrl+C to stop a ping that has none.
- Commands print nothing when they succeed, so check with a second command such as ls.
- You made the answers folder that later labs use and put a copy of a settings file in it. rm has no wastebasket, so copy a settings file before you change it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Kernel | The core program of Linux, which owns the hardware, memory and network interfaces | What Linux is, and why network labs use it |
| Shell | The program inside a terminal that reads what you type and runs it | The terminal and the shell |
| Prompt | The text that shows the machine, the folder and whether you are root | Reading the prompt |
| Option | A word, usually starting with a dash, that changes how a command behaves | Commands, options and arguments |
| Argument | A word that says what a command works on | Commands, options and arguments |
| Root directory | The top of the file tree, written / | The file tree |
| Absolute path | A path that starts with / and means the same file wherever you are | The file tree |
| Relative path | A path that starts from the folder you are in | The file tree |
| `PATH` | The list of folders bash searches, in order, for a command | Part 1 |
| Process | A program while it runs | Part 1 |
| Working directory | The folder you are in now | Part 1 |
| Gateway | The router a host sends traffic to when the destination is on another network | Scenario |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check shell-first-steps-commands
```

## Security lens

- The `#` in the prompt means every command you type runs as root, with no "are you sure?". A mistyped `rm` or a pasted command from a web page runs with full power.
- Never paste a command you have not read, here or on a real server: attackers publish "fixes" in forums that quietly add a user or download a program.
- Keep the current folder out of the search list. Otherwise a program planted in a folder you visit, named like a common command, runs in place of the real one. The research Unix's su command already left the current folder out of the search path, part of a long game against Trojan horse tricks such as a fake su left lying around to capture an administrator's password ([McIlroy, A Research UNIX Reader](https://mcilroy.cs.dartmouth.edu/reader.pdf)).
- Notice it: `history` lists what was typed in a shell, so you can see what a pasted block really did. The same list, saved in dot-bash_history, keeps whatever was typed as a command argument, a password included, so never type a secret on the command line.
- Stop it: on real machines, work as an ordinary user and borrow root only for the one command that needs it (lab 3).

## Further consideration

1. The prompt shows the host name so you know which machine you are on. What could go wrong in a network team where every router's host name was left as the default?
2. Why do you think Linux commands print nothing when they succeed, instead of "done"? When is that silence a problem?

## Reference

- [Android, Platform architecture](https://developer.android.com/guide/platform), Android Developers: Android as "an open source, Linux-based software stack" (Introduction)
- [GNU Bash manual](https://www.gnu.org/software/bash/manual/bash.html): §3.1 Shell syntax and §8 Command line editing, for how bash reads a line, Tab completion and history (Parts 1 and 2); §3.5 Shell Expansions, §3.7.1–3.7.2 Simple Command Expansion and Command Search and Execution, and §3.7.5 Exit Status, for splitting, expansion, the alias/function/builtin/`PATH` order, remembered locations and `$?` (bash fold)
- [Filesystem Hierarchy Standard 3.0](https://specifications.freedesktop.org/fhs/latest/): what `/etc`, `/var`, `/usr` and `/root` are for (Concepts)
- [BusyBox command help](https://busybox.net/downloads/BusyBox.html): `ls`, `cp`, `mv`, `mkdir` on the Alpine lab hosts (Parts 1 and 3)
- [GNU Coreutils manual, "What information is listed"](https://www.gnu.org/software/coreutils/manual/html_node/What-information-is-listed.html): the `total` line and the columns of `ls -l` (Parts 1 and 3)
- [ping(8), iputils](https://man7.org/linux/man-pages/man8/ping.8.html): the `-c` count option, the one-second default interval and ping's origin in 4.3BSD (Part 2, Part 2 Going deeper)
- [fork(2)](https://man7.org/linux/man-pages/man2/fork.2.html) and [execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html): how a new program is started (bash fold)
- `busybox --list` and `ls -l /bin/ls` on the lab host image (Alpine 3.20, BusyBox 1.36.1): 304 built-in commands, `/bin/ls`, `/bin/cp` and `/bin/mkdir` are links to `/bin/busybox` (Alpine fold)
- [Dennis M. Ritchie, "The Evolution of the Unix Time-sharing System"](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html), Language Design and Programming Methodology conference, Sydney, September 1979 (reprinted AT&T Bell Laboratories Technical Journal, 1984): how Unix began, the PDP-7 file system without path names, the shell's loop, the fork and exec split and its 27 lines, and why cd had to become a builtin (Introduction, Concepts, Part 1, bash fold, Going deeper folds)
- [D. M. Ritchie and K. Thompson, "The UNIX Time-Sharing System"](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/cacm.html), Communications of the Association for Computing Machinery 17(7), July 1974 (Bell System Technical Journal revision, 1978): design goals, the rooted tree and why, the dot and dot-dot entries, links and link counts, the set-user-ID mkdir, the shell searching /bin (Introduction, Concepts, Parts 1 and 3, files fold, Part 1 Going deeper)
- [M. Douglas McIlroy, "A Research UNIX Reader: Annotated Excerpts from the Programmer's Manual, 1971-1986"](https://mcilroy.cs.dartmouth.edu/reader.pdf): /bin overflowing and /usr/bin and the search path (Part 1), Ritchie's first man page, its format and its authors' names (Part 2 Going deeper), cp and mv cut back to one pair (Part 3, Part 3 Going deeper), su and the search path (Security lens)
- [Bash Reference Manual, on the bash maintainer's site](https://tiswww.case.edu/php/chet/bash/bashref.html): §1.1 the name and the Bourne shell, §1.2 builtins that must be in the shell, §3.7.5 why 0 means success and 126, 127 and 128 plus N, §6.9 the # in the prompt, §8.3 Readline and its Emacs-like default keys, §5.2 the default history file (Introduction, Concepts, Part 1, bash fold)
- [Bash FAQ, A1](https://tiswww.case.edu/php/chet/bash/FAQ): bash written by Brian Fox, maintained by Chet Ramey (Introduction)
- [POSIX.1-2024, XBD chapter 12, Utility Conventions](https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap12.html): §12.2 the option syntax guidelines and the double dash (Concepts), §12.1 the synopsis notation (Part 2)
- [Wikipedia, History of Linux](https://en.wikipedia.org/wiki/History_of_Linux): Torvalds, Helsinki, the 25 August 1991 announcement (Introduction)
- [Wikipedia, Filesystem Hierarchy Standard](https://en.wikipedia.org/wiki/Filesystem_Hierarchy_Standard): its start as the Filesystem Standard in 1994 and its roots in the Seventh Edition's hier(7) of 1979 (Part 1 Going deeper)
- [hier(7)](https://man7.org/linux/man-pages/man7/hier.7.html): /etc and /proc, and FHS 3.0 of 2015 (Concepts)
- [Rob Landley, BusyBox forensic analysis](https://busybox.net/~landley/forensics.txt), [BusyBox: About](https://busybox.net/about.html) and [Alpine Linux: About](https://alpinelinux.org/about/): Perens, the Debian bootloader and the 1995 origin, BusyBox's size-for-options trade-off, Alpine's musl and busybox base and container size (Alpine fold)
- [RFC 792](https://www.rfc-editor.org/rfc/rfc792.html): ICMP echo and echo reply, types 8 and 0, identifier and sequence number (Part 2, Part 2 Going deeper)
- [termios(3)](https://man7.org/linux/man-pages/man3/termios.3.html): Ctrl+C as the interrupt character that sends SIGINT (Part 2)
- [mkdir(2)](https://man7.org/linux/man-pages/man2/mkdir.2.html) and [unlink(2)](https://man7.org/linux/man-pages/man2/unlink.2.html): the write permission mkdir checks (Part 1); a removed name whose file is still open (files fold)
