# The shell: commands, help and the file tree

## Scenario

Every lab in this course hands you a terminal on a Linux machine. This series teaches you enough Linux to use it with confidence, one small step at a time, on a tiny network: two Linux hosts, `h1` and `h2`, with a router, `r1`, between them. Everything already works. In this first lab you type your first commands, learn to ask a command for help, find your way around the files, and make the folder that every later lab in the series writes its answers into.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `h1` | Linux host (Alpine) | your machine for this series | `eth1` `192.168.1.10/24`, gateway `192.168.1.1`; `eth2` unused until lab 4 |
| `r1` | FRRouting (FRR) router | joins the three networks | `eth1` `192.168.1.1/24`, `eth2` `192.168.2.1/24`, `eth3` `192.168.3.1/24`, `lo` `10.255.0.1/32` |
| `h2` | Linux host (Alpine) | a small server | `eth1` `192.168.2.10/24`, gateway `192.168.2.1` |

## Concepts for this lab

### What Linux is, and why network labs use it

Linux is an operating system (OS): the software that runs a computer's hardware and lets programs share it, like Windows or macOS. Most servers on the Internet run Linux, and so do many routers. The FRR router in this lab is a Linux machine running routing software, and the Nokia SR Linux routers in other labs are too. When you learn Linux, you are learning the ground most of the network stands on.

Linux has graphical desktops, but servers and routers are almost always driven by typing. That is what you will do here.

### The terminal and the shell

A **terminal** is the window you type into. The program inside it that reads what you type is the **shell**. The shell on `h1` is **bash** (the Bourne Again SHell), the most common one. Its whole job is a loop: show a prompt, read one line, run it, show the result, show the prompt again.

```mermaid
flowchart LR
  P["prompt<br/>h1:/#"] --> T["you type<br/>a line"]
  T --> E["Enter:<br/>the shell runs it"]
  E --> O["output<br/>appears"]
  O --> P
```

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

The prompt is how you avoid the classic mistake of typing a command on the wrong machine. Read it before you press Enter.

### Commands, options and arguments

Every command line has the same shape: the **command** first, then **options** that change how it behaves, then **arguments** that say what to work on, all separated by spaces.

```text
ping   -c 3   192.168.2.10
│      │      └── argument: what to ping
│      └── option -c with its value 3: stop after 3 replies
└── command: the program to run
```

Options usually start with one dash and one letter (`-c`), or two dashes and a word (`--help`). Several one-letter options can often be squeezed together: `ls -l -a` and `ls -la` mean the same thing. Linux is **case sensitive**: `-c` and `-C` are different options of `ping`, and a file called `Hosts` is not `hosts`.

### The file tree

Linux keeps every file in one tree that starts at `/`, called the **root directory** (no relation to the root user). A **path** names a file by the folders you pass through to reach it: `/etc/hosts` is the file `hosts` in the folder `etc` in `/`. A path that starts with `/` is **absolute**: it means the same file wherever you are. A path without the leading `/` is **relative** to the folder you are in.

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

A few folders you will meet again and again in this course:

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

The habit to take away: when a command's options or output look different from a web page,
check which implementation you're on before assuming you typed it wrong. The help text from the
command itself (Part 2) is always right for the machine in front of you.

</details>

## Before you start

Nothing: this is where the course's hands-on part begins. You need two parts of the interface:

- **Terminals.** Click a node to open its terminal. On `h1` and `h2` it is a bash shell. On `r1` it is the router's own command line, `vtysh`; a code block marked for `r1` with `bash` runs in `r1`'s Linux shell instead.
- **Paste buttons.** Every code block has a **⇥ paste** button that types the block into the node it names. You still press Enter, so read the block first.

## Part 1 — Your first commands

### The idea

A computer you reach through a terminal gives you no windows or icons to look at, so your first job on any machine is to ask it simple questions: who am I, where am I, what is here. Three tiny commands answer them, and engineers type them so often their fingers do it on their own.

Before you type, watch what happens to one command line. The shell doesn't know what `ls` is: it searches a list of folders, called `PATH`, for a program file with that name, then asks the kernel to run it.

```show
title: "How the shell runs ls /"
text: "Simulated: what happens inside h1 between Enter and the output."
tables:
  "h1: searching PATH for ls":
    columns: [folder, "ls here?"]
    rows: []
simulate:
  - caption: You press Enter. bash splits the line on spaces into the command ls and one argument, /.
    ports: {h1:eth1: {text: "bash: ls /", tone: info}}
  - caption: bash looks through each folder in PATH, in order, for a file called ls.
    tables: {"h1: searching PATH for ls": {set: [["/usr/local/sbin", "no"], ["/usr/local/bin", "no"], ["/usr/sbin", "no"], ["/usr/bin", "no"]]}}
  - caption: It finds /bin/ls. Had it found nothing, it would print "command not found".
    tables: {"h1: searching PATH for ls": {set: [["/sbin", "no"], ["/bin", "yes: /bin/ls"]]}}
  - caption: bash asks the kernel to start /bin/ls as a new process, with / as its argument, and waits.
    ports: {h1:eth1: {text: "running /bin/ls", tone: warn}}
  - caption: ls writes the folder names to the terminal and exits. bash shows the prompt again.
    ports: {h1:eth1: {text: "h1:/#", tone: ok}}
```

`echo $PATH` prints the list; `type ls` and `which ping` print where a command was found. A few commands, such as `cd`, are built into bash itself: `type cd` says `cd is a shell builtin`, because a separate program could not change the shell's own folder.

<details class="deeper"><summary>Going deeper: what bash really does with a command line</summary>

The card shows the `PATH` search; the whole sequence has a few more steps, and each one explains a
behaviour you will meet.

1. **Read and split.** bash reads the line and splits it into words on spaces. Quotes stop the
   split: `echo "a   b"` passes one word with the spaces kept.
2. **Expand.** bash replaces `$NAME` with the variable's value, `~` with your home folder, and
   patterns like `*.log` with the matching file names, *before* the command runs. The command
   never sees `*.log`, only the list of names (lab 7 uses this).
3. **Find the command,** in this order: an **alias** (a short name you defined), a **function**,
   a **builtin** (part of bash itself, like `cd`, `echo` or `type`), and only then a program file
   found by searching `PATH`. bash remembers where it found each program, so the second `ls` skips
   the search.
4. **Start a process.** For a program file, bash makes a copy of itself (the kernel call is
   `fork`) and the copy replaces itself with the program (`exec`), passing the words as
   arguments. bash waits for it to finish.
5. **Collect the exit status.** Every program ends with a number: `0` for success, anything else
   for a failure. bash stores it in `$?`; `echo $?` right after the failed `mkdir` prints `1`.
   Scripts (lab 7) branch on this number.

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

`hostname` prints the machine's name, `whoami` prints your user name, and `pwd` (print working directory) prints the folder you are in. They match the prompt `h1:/#`: machine `h1`, folder `/`, user root.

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

`ls` (list) shows the folders of the tree drawn above. `pyite-init.sh` is not standard Linux: it is the small script PYITE ran when the lab started, to give `h1` its addresses. You will read it in lab 7.

### Moving around

`cd` (change directory) moves you. With no argument it takes you home; `..` means "the folder above this one":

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

```show
title: "cd moves you around the tree"
text: "Simulated: the working folder on h1 after each command, and the prompt that shows it."
tables:
  "h1: where you are":
    columns: [item, value]
    rows:
      - [pwd, /]
      - [prompt, "h1:/#"]
simulate:
  - caption: "cd /etc: a path starting with / is read from the root of the tree, so you land in /etc wherever you were."
    tables: {"h1: where you are": {set: [[pwd, /etc], [prompt, "h1:/etc#"]]}}
  - caption: "cd ..: two dots mean the folder above this one. /etc's parent is /."
    tables: {"h1: where you are": {set: [[pwd, /], [prompt, "h1:/#"]]}}
  - caption: "cd with nothing after it takes you home. Root's home is /root, which the prompt shortens to ~."
    tables: {"h1: where you are": {set: [[pwd, /root], [prompt, "h1:~#"]]}}
```

**Predict.** `ls -l` gives the long form of a listing. In `ls -l /etc/hosts`, which part do you think is the size of the file, and which is the date it last changed?

```bash on:h1
ls -l /etc/hosts
```

```text
-rw-r--r--    1 root     root           295 Dec  7 03:40 /etc/hosts
```

Read it left to right: `-rw-r--r--` is the file's type and permissions (lab 3), `1` is the number of links, `root root` are the owner and group, `295` is the size in bytes, `Dec  7 03:40` is when it last changed, and then the name. Your date will differ, and the size may differ by a few bytes: PYITE writes this file each time the lab starts, with that run's management addresses.

### Two keys that save hours

- **Tab** completes what you are typing. Type `cd /et` and press Tab: the shell fills in `/etc/`. Press Tab twice when there is more than one match and it lists them. It also stops typos, because it only completes names that exist.
- **Up arrow** brings back your last command, and pressing it again goes further back. `history` lists everything you typed in this terminal, numbered.

### Make the answers folder

Every later lab in this series asks you to find something and write it into a file under `/root/answers` on `h1`, where the **Checks** panel reads it. Make that folder now. `mkdir` (make directory) does it:

**Task 1.** Make the folder `/root/answers` on `h1`, then list `/root` to see it.

```bash on:h1
mkdir /root/answers
ls -l /root
```

```text
total 4
drwxr-xr-x    2 root     root          4096 Dec  7 03:40 answers
```

The `d` at the start of `drwxr-xr-x` marks a directory. Run the same `mkdir` a second time and the shell refuses, which is how most Linux commands report a problem: one line naming the command and what went wrong.

```text
mkdir: can't create directory '/root/answers': File exists
```

### What happened

The shell split your line on spaces, found a program called `mkdir`, and ran it with one argument, `/root/answers`. `mkdir` asked the kernel to make a folder, and the kernel did, because you are root and root may write anywhere. Nothing printed, and that is normal: Linux commands are quiet when they succeed and speak only when something is wrong. That habit is why `ls` afterwards is worth typing: it is how you see the change.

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
  - text: "The number just before the date (295 in the sample above)"
    correct: true
    why: "Left to right: type and permissions, links, owner, group, size in bytes, date, name."
  - text: "1, the number after the permissions"
    why: "That's the number of links to the file, not its size."
  - text: "rw-r--r--"
    why: "Those are the permissions: who may read and write it."
```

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

Not every program accepts `--help`. `ping` on `h1` does not, and says so, then prints its help anyway:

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

The help is long, so it scrolls past. Lab 2 shows you how to page through long output and search it; for now, scroll back in the terminal.

`ip` uses the word `help`, and it works one level down too:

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

In help text, `[ ]` means optional, `{ a | b }` means pick one, and words in capitals are things you fill in.

**Predict.** By default `ping` on Linux never stops: it sends one echo request a second until you press **Ctrl+C**. Which option in `ping`'s help makes it stop by itself?

**Task 2.** Find `ping`'s option that sets how many packets to send, and write it, with its dash, into `/root/answers/count-option`. Writing a short answer into a file is one command; `echo` prints what you give it and `>` sends that into a file instead of the screen (lab 2 explains `>` properly):

```bash on:h1
echo YOUR-ANSWER > /root/answers/count-option
cat /root/answers/count-option
```

Replace `YOUR-ANSWER` with the option. `cat` shows what the file now holds. If you got it wrong, run `echo` again: `>` replaces what was there.

Then try it, and stop a never-ending one with **Ctrl+C**:

```bash on:h1
ping 192.168.2.10
```

Step through what that never-ending ping does on the wire, and what Ctrl+C changes:

```show
title: "ping without -c, until Ctrl+C"
text: "Live mode animates your real pings on the h1–r1 link: run ping 192.168.2.10 and watch one request and one reply a second, until you press Ctrl+C."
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

Help text is part of the program, written by the people who made it, so it always matches the version you have, unlike a web page you found. `ping`'s help listed `-c <count>` with "stop after <count> replies". **Ctrl+C** sends the running program a "stop now" signal (lab 3), which is how you get your prompt back from anything that runs forever.

```quiz
question: "ping 192.168.2.10 on h1 keeps going forever. What's the right fix next time?"
choices:
  - text: "Add -c with a count, such as ping -c 3, which ping's own help lists"
    correct: true
    why: "Help text ships with the program, so it matches the version you have."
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

## Part 3 — Copying, moving and removing files

### The idea

Before you change a settings file, you keep a copy of it, so you can put it back if the change goes wrong. That habit has saved more networks than any monitoring tool. The commands are short:

| Command | Does | Example |
|---|---|---|
| `cp SOURCE DEST` | copy a file | `cp /etc/hosts /root/hosts.bak` |
| `mv SOURCE DEST` | move or rename | `mv notes.txt old-notes.txt` |
| `rm FILE` | remove a file, for good | `rm old-notes.txt` |
| `touch FILE` | make an empty file | `touch /root/answers/test` |

The order is always the same: what you have first, where it goes second. `rm` has no wastebasket: a removed file is gone. Type it slowly, and never with a path you have not read twice.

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
-rw-r--r--    1 root     root           295 Dec  7 03:40 hosts.copy
```

```show
title: "Building the answers folder"
text: "Simulated: what Tasks 1 to 3 put in /root/answers on h1."
tables:
  "h1: ls -l /root/answers":
    columns: [name, size, made by]
    rows: []
simulate:
  - caption: Task 1. mkdir creates the empty folder /root/answers. ls -l shows nothing inside yet.
    ports: {h1:eth1: {text: "mkdir", tone: info}}
  - caption: Task 2. echo with > creates count-option and writes your answer and a line ending into it.
    tables: {"h1: ls -l /root/answers": {set: [["count-option", "3 bytes", "echo >"]]}}
  - caption: Task 3. cp reads /etc/hosts and writes the same 295 bytes into a new file, hosts.copy.
    tables: {"h1: ls -l /root/answers": {set: [["hosts.copy", "295 bytes", "cp"]]}}
    ports: {h1:eth1: {text: "cp done", tone: ok}}
```

### What happened

The copy has the same size, 295 bytes, because it holds the same bytes, but a new time: `cp` made a new file now, and `ls -l` shows when that file last changed. `count-option` is 3 bytes: two for `-c` and one for the invisible "end of line" character that `echo` adds. You now have every move you need to look around a Linux machine: where am I, what is here, go there, ask for help, make and copy things.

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

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check basics-linux-shell
```

## Security lens

- The `#` in the prompt means every command you type runs as root, with no "are you sure?". A mistyped `rm` or a pasted command from a web page runs with full power.
- Never paste a command you have not read, here or on a real server: attackers publish "fixes" in forums that quietly add a user or download a program.
- Notice it: `history` lists what was typed in a shell, so you can see what a pasted block really did.
- Stop it: on real machines, work as an ordinary user and borrow root only for the one command that needs it (lab 3).

## Further consideration

1. The prompt shows the host name so you know which machine you are on. What could go wrong in a network team where every router's host name was left as the default?
2. Why do you think Linux commands print nothing when they succeed, instead of "done"? When is that silence a problem?

## Reference

- [GNU Bash manual, §3.1 Shell syntax and §8 Command line editing](https://www.gnu.org/software/bash/manual/bash.html): how bash reads a line, Tab completion and history (Parts 1 and 2)
- [Filesystem Hierarchy Standard 3.0](https://refspecs.linuxfoundation.org/FHS_3.0/fhs/index.html): what `/etc`, `/var`, `/usr` and `/root` are for (Concepts)
- [BusyBox command help](https://busybox.net/downloads/BusyBox.html): `ls`, `cp`, `mv`, `mkdir` on the Alpine lab hosts (Parts 1 and 3)
- [ping(8), iputils](https://man7.org/linux/man-pages/man8/ping.8.html): the `-c` count option (Part 2)
- [GNU Bash manual, §3.5 Shell Expansions, §3.7.1–3.7.2 Simple Command Expansion and Command Search and Execution, §3.7.5 Exit Status](https://www.gnu.org/software/bash/manual/bash.html): splitting, expansion, the alias/function/builtin/`PATH` order, remembered locations and `$?` (bash fold)
- [fork(2)](https://man7.org/linux/man-pages/man2/fork.2.html) and [execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html): how a new program is started (bash fold)
- `busybox --list` and `ls -l /bin/ls` on the lab host image (Alpine 3.20, BusyBox 1.36.1): 304 built-in commands, `/bin/ls`, `/bin/cp` and `/bin/mkdir` are links to `/bin/busybox` (Alpine fold)
