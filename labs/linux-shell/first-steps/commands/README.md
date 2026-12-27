# The shell: commands, help and the file tree

## Before you start

Nothing: this is where the course's hands-on part begins, and you need no Linux yet. You need three parts of the PYITE interface:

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

Most servers on the Internet run Linux, and so do many routers: the FRR router in this lab is a Linux machine running routing software, and so are the Nokia SR Linux routers in other labs.

Servers and routers are almost always driven by typing, and so is this lab. The module's primer (`shell-primer`) tells the longer story of the kernel, the shell and the file tree.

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

Read the prompt before you press Enter: it is how you avoid typing a command on the wrong machine.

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

Linux is **case sensitive**: capital and small letters are different. `-c` and `-C` are different options of `ping`, and a file called `Hosts` is not `hosts`.

### The file tree

Linux keeps every file in one tree that starts at `/`, called the **root directory** (no relation to the root user). Folders are also called **directories**; the two words mean the same thing.

A **path** names a file by the folders you pass through to reach it, like a street address read from the country down. `/etc/hosts` is the file `hosts` in the folder `etc` in `/`. A path that starts with `/` is **absolute**: it means the same file wherever you are. A path without the leading `/` is **relative**: it starts from the folder you are in, so `answers/count-option`, typed while you are in `/root`, means `/root/answers/count-option`.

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

A few commands, such as `cd` (below), are built into bash itself instead of being separate files.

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

Run the same `mkdir` a second time and it refuses. This is how most Linux commands report a problem: one line naming the command and what went wrong.

```text
mkdir: can't create directory '/root/answers': File exists
```

### What happened

The shell split your line on spaces, found a program called `mkdir`, and ran it with one argument, `/root/answers`. `mkdir` asked the kernel to make a folder, and the kernel did, because you are root and root may write anywhere. Nothing printed, and that is normal: Linux commands are quiet when they succeed and speak only when something is wrong. That is why `ls` afterwards is worth typing: it shows you the change.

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

A new line appears every second, and it never stops by itself. Press **Ctrl+C** to stop it: `ping` prints a short summary of the packets sent, received and lost, and you get the prompt back.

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
labctl check shell-first-steps-commands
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

- [GNU Bash manual](https://www.gnu.org/software/bash/manual/bash.html): §3.1 Shell syntax and §8 Command line editing, for how bash reads a line, Tab completion and history (Parts 1 and 2); §3.5 Shell Expansions, §3.7.1–3.7.2 Simple Command Expansion and Command Search and Execution, and §3.7.5 Exit Status, for splitting, expansion, the alias/function/builtin/`PATH` order, remembered locations and `$?` (bash fold)
- [Filesystem Hierarchy Standard 3.0](https://refspecs.linuxfoundation.org/FHS_3.0/fhs/index.html): what `/etc`, `/var`, `/usr` and `/root` are for (Concepts)
- [BusyBox command help](https://busybox.net/downloads/BusyBox.html): `ls`, `cp`, `mv`, `mkdir` on the Alpine lab hosts (Parts 1 and 3)
- [GNU Coreutils manual, "What information is listed"](https://www.gnu.org/software/coreutils/manual/html_node/What-information-is-listed.html): the `total` line and the columns of `ls -l` (Parts 1 and 3)
- [ping(8), iputils](https://man7.org/linux/man-pages/man8/ping.8.html): the `-c` count option (Part 2)
- [fork(2)](https://man7.org/linux/man-pages/man2/fork.2.html) and [execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html): how a new program is started (bash fold)
- `busybox --list` and `ls -l /bin/ls` on the lab host image (Alpine 3.20, BusyBox 1.36.1): 304 built-in commands, `/bin/ls`, `/bin/cp` and `/bin/mkdir` are links to `/bin/busybox` (Alpine fold)
