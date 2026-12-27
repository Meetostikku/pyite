# Root, permissions, editing a file and processes

## Before you start

- `shell-first-steps-files-and-pipes`: `cat`, `grep`, pipes and `tail -f /var/log/pinger.log`.

## Scenario

So far you have been **root** on `h1`: the one user who may do anything. This lab has three jobs, one per Part:

1. See what an ordinary user may not do, and why. Along the way you learn to read the permission string that `ls -l` prints.
2. Edit a settings file with the `vi` editor, so that `h1` can reach `h2` by a name instead of an address.
3. Find the background job that has been pinging `h2` since the lab started, and stop it.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `h1` | Linux host (Alpine) | your machine | `eth1` `192.168.1.10/24`, gateway `192.168.1.1` |
| `r1` | FRRouting (FRR) router | joins the networks | `eth1` `192.168.1.1/24`, `eth2` `192.168.2.1/24` |
| `h2` | Linux host (Alpine) | a small server | `eth1` `192.168.2.10/24`, gateway `192.168.2.1` |

> **What's real here.** `h1` and `h2` are small Alpine Linux containers, not full computers. The users, file permissions, the `/etc/hosts` file and the processes you work with are real Linux, and they behave as on any Linux system. Four things differ from a normal server, and the lab says so where you meet them:
>
> - **You start as root, and there is no `sudo`.** On a real machine you would log in as an ordinary user (Concepts explains `sudo`).
> - **The commands are BusyBox's small versions** of `vi`, `ps`, `pgrep`, `adduser` and `su` (see Reference). Full distributions ship larger versions, so their options and output can look a little different.
> - **No service manager.** Full Linux systems start their services with systemd; here a short script starts them (Concepts, "Services").
> - **Process 1 is `tini`**, a tiny starter program, rather than the program a full system boots with (Part 3).

## Concepts for this lab

### Users, groups and root

Linux was built for many people sharing one computer. So every file and every running program belongs to a **user**. Each user has a name and a number, the user identifier (UID).

Users can also share access through **groups**. Each group has a name and a number too, the group identifier (GID), and a user can belong to several. The **kernel**, the core of Linux that every program must ask before it opens a file or changes a setting, only looks at the numbers. The names are for people.

One user is special: **root**, UID 0. The kernel skips almost every permission check for root. That is why network settings need root: changing an address or a route changes the machine for everybody.

On your own Linux laptop or server you log in as an ordinary user. You borrow root for one command at a time with **`sudo`** (substitute user, do). For example, `sudo ip link set eth2 up` runs just that one command as root, after checking that you are allowed to. The PYITE virtual machine (VM) works this way, which is why the commands in the **Verify** sections read `sudo labctl ...`. The lab hosts have no `sudo`: their terminals are already root. That is fine for a throwaway lab and wrong for a real server.

### Permissions: read, write, execute, for three kinds of people

Every file says who may do what with it. It answers for three kinds of people: its **owner** (one user), its **group** (the members of one group), and **others** (everyone else). For each of them it holds three yes-or-no permissions: read, write and execute.

`ls -l` shows all of this as ten characters at the start of each line. Here is the line for `/etc/shadow`, the file that holds the users' password hashes (scrambled forms of the passwords), taken apart:

```text
-rw-r-----    1 root     shadow   542 Dec  7 03:34 /etc/shadow
│└┬┘└┬┘└┬┘      └─┬─┘    └─┬──┘
│ │  │  │         owner    group
│ │  │  └── others: ---  nothing
│ │  └── group shadow: r--  read only
│ └── owner root: rw-  read and write
└── type: - file, d directory, l link, s socket
```

| Letter | On a file | On a directory |
|---|---|---|
| `r` | read its contents | list the names in it |
| `w` | change it | add, remove or rename files in it |
| `x` | run it as a program | go into it (`cd`) |

A dash (`-`) in a letter's place means "no". So `rw-` reads "read yes, write yes, execute no".

The kernel uses only **one** of the three sets for you, picked in this order:

1. If you are the file's owner, it uses the owner's three letters.
2. Otherwise, if you are in the file's group, it uses the group's three.
3. Otherwise, it uses the last three, the ones for others.

`chmod` (change mode) changes the letters. For example, `chmod +x script.sh` adds `x` so a script can be run as a program (`basics-linux-scripting`).

<details class="deeper"><summary>Going deeper: permissions as numbers, the default for new files, and three special bits</summary>

Each set of three letters is three bits, so engineers often write permissions as three octal
digits: `r` = 4, `w` = 2, `x` = 1, added up per set. `rw-r--r--` is 6, 4, 4, written `644`;
`rwxr-xr-x` is `755`; `/etc/shadow`'s `rw-r-----` is `640`. `chmod 640 FILE` sets exactly that.

New files don't start with every permission. The process's **umask** says which bits to remove;
the usual value, `022`, removes write for group and others, so a new file gets `644` and a new
directory `755`. That's why `hosts.copy` in lab 1 came out `-rw-r--r--` without anyone choosing it.

Three extra bits appear in place of an `x` in `ls -l`:

- **setuid** (`s` in the owner's `x` place): the program runs with its *owner's* identity, not the
  caller's. `su` is setuid root, which is how an ordinary user can become root after giving a
  password. Every setuid-root program is a target for attackers, so systems keep the list short.
- **setgid** (`s` in the group's place): runs with the file's group; on a directory, new files
  inherit the directory's group.
- **sticky** (`t` in the others' place, on a directory): only a file's owner may delete it, even if
  everyone may write the directory. `/tmp` is `drwxrwxrwt` for exactly that reason.

</details>

### Processes

A **process** is a program while it runs. A program file on disk is like a recipe; a process is someone cooking from it. The same program file, `/bin/ping`, can run as many processes at once.

The kernel keeps four facts about every process, and `ps` (Part 3) shows them:

- its number, the process identifier (PID);
- its **parent**, the process that started it, given by the parent's number, the parent process identifier (PPID);
- its owner, the user it runs as;
- the command line it was started with.

Process 1 is the first one started. In these lab containers it is `tini`, and it starts everything else, as the diagram shows. (`nf-services` and `/pyite-init.sh` are the lab's own start-up scripts.)

```mermaid
flowchart TD
  T["PID 1<br/>tini"] --> S["nf-services<br/>the lab's service script"]
  T --> Z["sleep infinity"]
  Z --> L["socat listeners<br/>ports 22, 443, 53"]
  T --> I["bash /pyite-init.sh<br/>the lab's setup script"]
  I --> P["ping -D -i 5 192.168.2.10<br/>the background pinger"]
  S --> W["python3 web server<br/>port 80"]
```

You stop a process by sending it a **signal**: a small numbered message that the kernel delivers to it. Three are worth knowing now:

| You do | Signal sent | Means |
|---|---|---|
| `kill PID` | 15, `TERM` (terminate) | "please finish and exit" |
| press Ctrl+C | 2, `INT` (interrupt) | an interrupt from the keyboard: by default, exit |
| `kill -9 PID` | 9, `KILL` | the process can't catch or refuse it |

`KILL` is the last resort, because the program gets no chance to clean up first.

### Services and their logs on full Linux systems

Long-running background programs, such as a web server or a routing program, are called **services** or **daemons**. On most full Linux distributions a manager called **systemd** looks after them. It starts them in order, restarts them if they crash, and collects their logs: `systemctl status NAME` shows a service and `journalctl -u NAME` its log.

The lab containers don't run systemd. `h1`'s services are started by a short script, and the FRRouting (FRR) routing programs on `r1` by FRR's own `watchfrr`. You find them with `ps` either way, which works on every Linux system.

## Part 1 — Who may do what

### The idea

Permissions protect the machine from mistakes as much as from attackers. The file that holds password hashes, `/etc/shadow`, is unreadable to ordinary users, so a compromised web server running as an ordinary user cannot copy it. To see that protection, you need an ordinary user to try with.

### See it

First, check who you are. `id` (identity) prints your user and groups, by number and by name:

```bash on:h1
id
```

```text
uid=0(root) gid=0(root) groups=0(root),0(root),1(bin),2(daemon),3(sys),4(adm),6(disk),10(wheel),11(floppy),20(dialout),26(tape),27(video)
```

Read it field by field:

| Field | Value | Meaning |
|---|---|---|
| `uid=` | `0(root)` | your user: number 0, name root |
| `gid=` | `0(root)` | your main group, the one new files get |
| `groups=` | `0(root),1(bin),…` | every group you belong to, each as number(name) |

UID 0 means you are root. Now compare two files that both describe users. `ls -l` with two file names prints one line for each:

```bash on:h1
ls -l /etc/passwd /etc/shadow
```

```text
-rw-r--r--    1 root     root          1231 Dec  7 03:34 /etc/passwd
-rw-r-----    1 root     shadow         542 Dec  7 03:34 /etc/shadow
```

Both files belong to the user `root`. `/etc/passwd` lists the users, and anyone may read it: others get `r--`. `/etc/shadow` holds the password hashes, belongs to the group `shadow`, and others get nothing: `---`. (The other columns, a link count, size in bytes and date, are taken apart in `shell-files-tree`.)

**Task 1.** Make an ordinary user called `learner`, without a password. You need one to try things as; root can do everything, so it can't show you what's forbidden.

| Command | What it does |
|---|---|
| `adduser -D learner` | makes the user `learner`; `-D` means "don't assign a password", so the account can't log in by itself, but root can switch to it |
| `id learner` | prints `learner`'s numbers, to check it exists |
| `tail -1 /etc/passwd` | prints the last line (`-1`: one line) of the user list, where the new user was added |

```bash on:h1
adduser -D learner
id learner
tail -1 /etc/passwd
```

```text
uid=1000(learner) gid=1000(learner) groups=1000(learner)
learner:x:1000:1000:Linux User,,,:/home/learner:/bin/sh
```

`id` shows `learner` got UID 1000 and its own group, also 1000. The `/etc/passwd` line holds the same facts, separated by colons: the name, `x` (the password hash is kept in `/etc/shadow` instead), the UID, the GID, a description, the home directory and the shell the user gets.

**Predict.** `su learner -c "COMMAND"` runs one command as `learner`. (`su` means substitute user; `-c` gives it the command to run. Root needs no password to do this.) Which of these will work as `learner`: reading `/etc/hosts`, reading `/etc/shadow`, writing `/etc/hosts`, bringing up an interface?

Before you run them, here is what each line tries. `;` runs two commands one after the other, and `>` writes a command's output into a file, replacing what was there.

| Line | Tries to |
|---|---|
| `id; cat /etc/shadow` | show who it runs as, then read `/etc/shadow` |
| `head -1 /etc/hosts` | read the first line of `/etc/hosts` |
| `echo hi > /etc/hosts` | overwrite `/etc/hosts` with the word `hi` (it will be refused, so the file is safe) |
| `ip link set eth2 up` | switch on the interface `eth2` |

```bash on:h1
su learner -c "id; cat /etc/shadow"
su learner -c "head -1 /etc/hosts"
su learner -c "echo hi > /etc/hosts"
su learner -c "ip link set eth2 up"
```

```text
cat: can't open '/etc/shadow': Permission denied
uid=1000(learner) gid=1000(learner) groups=1000(learner)
127.0.0.1 localhost
sh: can't create /etc/hosts: Permission denied
RTNETLINK answers: Operation not permitted
```

```show
title: "The kernel checks /etc/shadow for learner"
text: "Simulated: the questions the kernel asks when cat, running as learner (UID 1000), opens /etc/shadow (-rw-r----- root shadow)."
simplifies: "Only the check for this one file is drawn. The kernel also checks the directories on the way (/ and /etc), which learner may search, and it compares numbers (UIDs and GIDs), not the names shown here."
stage:
  nodes:
    cat: {at: [60, 120], icon: "⌨", label: "cat (as learner)"}
    kernel: {at: [280, 120], kind: server, label: "kernel"}
    shadow: {at: [500, 120], icon: "📄", label: "/etc/shadow"}
  links:
    - cat-kernel
    - kernel-shadow
tables:
  "kernel: permission check":
    columns: [question, answer, so the kernel]
    rows: []
simulate:
  - caption: "cat, running as learner, asks the kernel to open /etc/shadow for reading. Programs can't open files themselves; the kernel decides."
    send: [{from: cat, to: kernel, label: "open for reading, uid 1000", color: "#1c7ed6"}]
  - caption: "First question: is the caller root, UID 0? learner is UID 1000, so no. The kernel must check the permission letters."
    tables: {"kernel: permission check": {set: [["UID 0 (root)?", "no", "checks the letters"]]}}
  - caption: "Is learner the file's owner? The owner is root, so no. The owner's letters, rw-, don't apply."
    send: [{from: kernel, to: shadow, label: "read owner, group, letters", color: "#1c7ed6"}]
    tables: {"kernel: permission check": {set: [["the owner (root)?", "no", "skips rw-"]]}}
  - caption: "Is learner in the file's group, shadow? No, so the group's letters, r--, don't apply either."
    tables: {"kernel: permission check": {set: [["in group shadow?", "no", "skips r--"]]}}
  - caption: "That leaves the last three letters, for others: ---. There is no r, so the kernel refuses, and cat prints Permission denied. /etc/hosts gives others r--, which is why the same check lets learner read that file."
    tables: {"kernel: permission check": {set: [["everyone else", "yes", "uses ---: no read"]]}}
    send: [{from: kernel, to: cat, label: "Permission denied", color: "#c92a2a"}]
```

### What happened

Line by line, against the output:

- **`cat /etc/shadow`: refused.** `learner` is UID 1000. It is not the owner of `/etc/shadow` and not in group `shadow`, so the kernel used the last three letters, `---`, and refused, as the card shows.
- **`id`: worked**, and showed the command really ran as `learner`, UID 1000. (The `id` line printed after the error only because errors and normal output reach the screen by separate paths.)
- **`head -1 /etc/hosts`: worked.** `/etc/hosts` gives others `r--`, so reading is allowed.
- **`echo hi > /etc/hosts`: refused.** Others have no `w`, so the shell `sh` couldn't open the file for writing. `/etc/hosts` is unchanged.
- **`ip link set eth2 up`: refused**, by the kernel's network code rather than by a file. Changing interfaces needs root's network administration power, whatever any file's permissions say.

So an ordinary user can read what others may read and nothing more.

<details class="deeper"><summary>Going deeper: root is really a bundle of capabilities</summary>

Modern Linux doesn't treat root as one all-or-nothing switch. It splits root's power into about
forty **capabilities**, and the kernel checks the one that matches each action. A few that network
work touches:

| Capability | Lets a process | Example |
|---|---|---|
| `CAP_NET_ADMIN` | change interfaces, addresses, routes, firewall rules | `ip link set eth2 up`, `ip route add` |
| `CAP_NET_RAW` | open raw sockets and capture packets | `tcpdump`, some versions of `ping` and `traceroute` |
| `CAP_NET_BIND_SERVICE` | listen on a port below 1024 | a web server on port 80 |
| `CAP_SYS_ADMIN` | a long list of administrative actions | mounting file systems |

`RTNETLINK answers: Operation not permitted` is what you see when a process lacks `CAP_NET_ADMIN`:
`ip` talks to the kernel's routing code over a channel called **netlink**, and the kernel refused
the request. Capabilities are also how containers stay contained: a container's "root" is usually
given only some of them, so it can manage its own interfaces without being able to reconfigure the
host. And a daemon can keep just the one capability it needs and drop the rest, which is safer than
running as full root.

</details>

```quiz
question: "As learner, cat /etc/shadow is refused but cat /etc/hosts works. What does the kernel check?"
choices:
  - text: "learner is neither owner nor in the file's group, so it uses the 'others' letters: --- for shadow, r-- for hosts"
    correct: true
    why: "Permissions are three sets of rwx: owner, group, others. The first set that applies decides."
  - text: "Whether learner has a password"
    why: "learner has none; file access depends on UID and group, not on a password."
  - text: "Whether the file is under /etc"
    why: "Both are under /etc; their permissions differ."
```

```quiz
question: "Why can root read /etc/shadow when nobody else can?"
choices:
  - text: "Root, UID 0, isn't held to file permissions"
    correct: true
    why: "That's why every command typed at a # prompt can do anything, and why daemons run as their own users."
  - text: "Root owns every file"
    why: "Many files have other owners; root can read them anyway."
  - text: "/etc/shadow has a special root-only letter"
    why: "Its permissions are ordinary letters; root simply bypasses them."
```

## Part 2 — Editing a file with vi

### The idea

Sooner or later you must change a settings file by hand, on a machine with no graphical editor. The editor you can count on finding on every Linux and Unix system, including this small one, is **vi**.

Many systems also have **nano**, which shows its keys at the bottom of the screen and is easier to start with: `nano FILE`, type, Ctrl+O to save, Ctrl+X to quit. The lab hosts don't have nano, so you learn the few vi keys you need.

The safe habit for any settings file has four steps, shown below: keep a copy (`cp FILE FILE.bak`), edit, read the result back, then test that it works. This Part's task does the last three on `/etc/hosts`.

```mermaid
flowchart LR
  B["cp FILE FILE.bak"] --> E["vi FILE"]
  E --> C["cat FILE<br/>check it"]
  C --> T["test: ping web"]
```

### vi in five keys

The one thing that surprises everyone: vi has **modes**. It opens in *command mode*, where each key is a command, not text. Typing a word there runs a string of commands. You press `i` to switch to *insert mode*, where keys type text, and `Esc` to go back to command mode. When in doubt, press `Esc`.

```mermaid
stateDiagram-v2
  [*] --> Command: vi FILE
  Command --> Insert: i (or o, a new line)
  Insert --> Command: Esc
  Command --> Saved: type #58;wq and Enter
  Command --> Abandoned: type #58;q! and Enter
```

| Keys (in command mode) | Does |
|---|---|
| arrow keys | move |
| `G` | jump to the last line |
| `o` | open a new line below and start inserting |
| `i` | start inserting where the cursor is |
| `x` | delete the character under the cursor |
| `dd` | delete the whole line |
| `Esc`, then `:wq` Enter | write (save) and quit |
| `Esc`, then `:q!` Enter | quit **without** saving: your way out of any mess |

### What the file is for

Programs let you type a name, such as `h2`, where an address is needed. Before they can send anything, the name must be turned into an address. `/etc/hosts` is the simplest place to find the answer: a list kept on this machine. Each line holds an address, then spaces or a Tab, then one or more names for it. Linux checks this file before it asks the Domain Name System (DNS), the Internet's shared directory of names. Look at it:

```bash on:h1
cat /etc/hosts
```

```text
127.0.0.1 localhost
::1 localhost ip6-localhost ip6-loopback
192.168.1.10 h1 h1-eth1
192.168.3.10 h1-eth2
10.255.0.1 r1 r1-lo
192.168.1.1 r1-eth1
192.168.2.1 r1-eth2
192.168.3.1 r1-eth3
192.168.2.10 h2 h2-eth1
```

PYITE wrote these lines from the lab's addressing plan, one name for every node:

- Each name leads to the node's **lab** address, never to the management network on `eth0` that PYITE uses to control the containers.
- A router's name (`r1`) is its loopback, an address that belongs to the router itself rather than to one cable.
- A host's name (`h2`) is its first address, and every interface has a name of its own, such as `r1-eth2`.

So `ping h2` goes through `r1`, like every packet in the lab. A name the file doesn't list, such as `web`, finds no address at all.

**Predict.** If you add a line `192.168.2.10 web`, will `ping web` cross `r1`? How could the `ttl=` in ping's output tell you? (TTL, time to live, is a counter in every Internet Protocol (IP) packet: the sender sets it, and every router that passes the packet on lowers it by one.)

```show
title: "ping web: a name lookup, then packets through r1"
text: "Live mode shows your ping web on h1–r1 once Task 2 is done. Simulate shows the lookup first."
simplifies: "The table holds only the two lines that matter here; the real file has a line for every node and interface. The echo request's own TTL is left out."
live: {link: "h1:eth1", filter: "icmp", match: "request|reply", label: "ping web", color: "#e8590c"}
tables:
  "h1: /etc/hosts lookup":
    columns: [name, address, network]
    rows:
      - [h2, "192.168.2.10", lab]
simulate:
  - caption: Today the name h2 leads to 192.168.2.10, and no line names web, so it leads nowhere.
  - caption: You add the line 192.168.2.10 web. Linux reads /etc/hosts before it asks DNS.
    tables: {"h1: /etc/hosts lookup": {set: [[web, "192.168.2.10", lab]]}}
  - caption: ping web finds 192.168.2.10 and sends its echo request through the gateway r1.
    send:
      - {path: [h1, r1, h2], label: "echo request", color: "#e8590c"}
  - caption: "h2 answers with an echo reply that starts with TTL 64. r1 passes it on and lowers the TTL by one, so it reaches h1 as ttl=63. That 63 is ping's proof the packets crossed one router."
    send:
      - {path: [h2, r1, h1], label: "echo reply ttl=63", color: "#c2255c"}
```

**Task 2.** Give `h2`'s lab address the name `web`: open `/etc/hosts` in vi, add the line `192.168.2.10 web` at the end, save, and ping the name.

```bash on:h1
vi /etc/hosts
```

In vi, one key at a time:

1. `G` jumps to the last line.
2. `o` opens a new line below it and switches to insert mode.
3. Type `192.168.2.10 web`.
4. `Esc` goes back to command mode.
5. Type `:wq` and press Enter to write the file and quit.

```show
title: "vi's two modes, key by key"
text: "Step through Task 2's five keys and the mode vi is in after each one."
simplifies: "Only the keys of Task 2; vi's other modes, such as visual mode, are left out."
scene:
  type: lanes
  from: "shell-first-steps-users-processes, Task 2's keys in vi on h1"
  lanes: [{cmd: command mode}, {ins: insert mode}]
  slots: [{open: vi /etc/hosts}, {g: G}, {o: o}, {type: type the line}, {esc: Esc}, {wq: ":wq Enter"}]
  items:
    - {id: start, lane: cmd, at: open, text: opens here}
    - {id: g, lane: cmd, at: g, text: last line, hidden: true}
    - {id: o, lane: ins, at: o, text: new line below, hidden: true}
    - {id: line, lane: ins, at: type, text: 192.168.2.10 web, hidden: true}
    - {id: esc, lane: cmd, at: esc, text: back to commands, hidden: true}
    - {id: wq, lane: cmd, at: wq, text: write and quit, hidden: true}
start: {pins: {now: open}}
simulate:
  - caption: "vi opens /etc/hosts in command mode: every key is a command, not text."
    mark: {start: info}
  - caption: "G is a command: jump to the last line of the file."
    pins: {now: g}
    add: [g]
  - caption: "o opens a new line below the cursor and switches to insert mode."
    pins: {now: o}
    add: [o]
    mark: {o: warn}
  - caption: "In insert mode keys type text. You type 192.168.2.10 web."
    pins: {now: type}
    add: [line]
    mark: {line: {text: 192.168.2.10 web, tone: ok}}
  - caption: "Esc goes back to command mode. When in doubt, press Esc."
    pins: {now: esc}
    add: [esc]
  - caption: ":wq and Enter write the file and quit. Nothing was saved before this; :q! instead would have left the file as it was."
    pins: {now: wq}
    add: [wq]
    mark: {wq: ok}
```

If vi ever confuses you, press `Esc` twice, type `:q!` and Enter, and start again: nothing is saved until `:w`.

Then read the result back and test it. `tail -2` prints the file's last two lines, and `ping -c2` sends just two pings (`-c` is the count) instead of running until you stop it:

```bash on:h1
tail -2 /etc/hosts
ping -c2 web
```

### What happened

`tail -2` showed your new line at the end of the file. Then `ping web` looked the name up in `/etc/hosts`, found `192.168.2.10`, and sent its packets through `r1`. The replies show `ttl=63`: one less than the 64 `h2` started with, because one router passed them on.

Any program on `h1` that uses a name (`curl http://web/`, `ssh`) now gets the same answer. Editing `/etc/hosts` is the oldest form of name resolution there is: the Internet used one shared hosts file until DNS replaced it in the 1980s.

```quiz
question: "You're stuck in vi and have typed things you don't want saved. How do you get out?"
choices:
  - text: "Esc, then :q! and Enter"
    correct: true
    why: "Esc returns to command mode; :q! quits without saving. Nothing is written until :w."
  - text: "Ctrl+C"
    why: "In vi that doesn't quit; you stay in the editor."
  - text: "Esc, then :wq and Enter"
    why: "That saves your unwanted changes, then quits."
```

```quiz
question: "After adding 192.168.2.10 web to /etc/hosts, ping web shows ttl=63. What does that tell you?"
choices:
  - text: "The reply crossed one router: h2 sent it with TTL 64 and r1 took one off"
    correct: true
    why: "The name points at a lab address, so the packets cross r1, which takes one off the TTL."
  - text: "h2 is 63 hops away"
    why: "TTL counts down from the sender's start value (64 here); 63 means one router."
  - text: "DNS answered the name"
    why: "Linux checks /etc/hosts before DNS, and that's where it found web."
```

## Part 3 — Finding and stopping a process

### The idea

A process you forgot, or one that should not be there, can fill a disk with logs, hold a port another program needs, or quietly send traffic. The method is always the same three steps: find it by name with `ps` or `pgrep`, read its PID, and stop it with `kill`. Your target is the background pinger from lab 2.

### See it

`ps` (process status) lists processes. `-o` picks which columns it prints, by name, separated by commas:

| You ask for | Column heading | Shows |
|---|---|---|
| `pid` | `PID` | the process's number |
| `ppid` | `PPID` | its parent's number |
| `user` | `USER` | the user it runs as |
| `etime` | `ELAPSED` | how long it has been running |
| `args` | `COMMAND` | the full command line it was started with |

```bash on:h1
ps -o pid,ppid,user,etime,args
```

```text
PID   PPID  USER     ELAPSED COMMAND
    1     0 root      1:16   /sbin/tini -- /usr/local/bin/nf-services
    7     1 root      1:16   sleep infinity
   10     1 root      1:16   lldpd: monitor.
   13    10 lldpd     1:16   lldpd: connected to r1.
   15     1 root      1:16   iperf3 -s -D --server-bitrate-limit 50M 2
   18     7 root      1:16   socat -T5 TCP-LISTEN:22,fork,reuseaddr SYSTEM:echo h1 tcp/22
   21     1 root      1:16   {nf-services} /bin/bash /usr/local/bin/nf-services
   22     7 root      1:16   socat -T5 TCP-LISTEN:443,fork,reuseaddr SYSTEM:echo h1 tcp/443
   23     7 root      1:16   socat -T5 UDP-RECVFROM:53,fork,reuseaddr SYSTEM:echo h1 udp/53
   26    21 root      1:16   python3 -m http.server 80
   45     1 root      1:16   bash /pyite-init.sh
   46    45 root      1:16   ping -D -i 5 192.168.2.10
  313     0 root      0:01   ps -o pid,ppid,user,etime,args
```

Your PIDs and times will differ. Things to notice, top to bottom:

- **PID 1, `tini`**, has PPID 0. A process whose parent is outside the container shows PPID 0, because the container can't see that parent.
- **`USER`** is `root` for almost everything. The exception is `lldpd` (PID 13), a daemon that runs as its own ordinary user, also called `lldpd`, so a bug in it can't do root's damage.
- **The listeners** (`socat`, `python3`, `iperf3`) are the services `basics-linux-socat` talks to.
- **PID 46, `ping -D -i 5 192.168.2.10`**, is the pinger. Its PPID is 45, the lab's set-up script `bash /pyite-init.sh`. (`-i 5` means one ping every 5 seconds; `-D` prints a timestamp on each line of its log.)
- **The last line is `ps` itself**, caught while it ran. Its PPID is 0 too: your terminal was opened from outside the container.

Reading the whole list works, but there is a quicker way. `pgrep` (process grep) prints the PIDs of processes whose name matches, and `-l` adds the name next to each:

```bash on:h1
pgrep -l ping
```

```text
46 ping
```

Two more ways to look, for later:

- `top` shows the same list sorted by how busy each process is, refreshed every few seconds. Press `q` to leave it.
- On `r1`, plain `ps` shows FRR's daemons: `zebra`, which writes routes into the kernel, `mgmtd`, `staticd`, and `watchfrr`, which restarts any that die. Later labs add `ospfd`, `bgpd` and others to that list.

```bash on:r1
ps
```

**Predict.** `kill` asks a process to exit with signal 15. After you kill the pinger, what will `tail -f /var/log/pinger.log` show?

```show
title: "kill sends TERM to the pinger"
text: "Live mode animates the pinger's real pings on h1–r1 every 5 seconds: after Task 3 they stop. Simulate walks the process tree."
simplifies: "The table shows only the pinger's branch of the process tree; the services and their parents are left out. The signal travels inside h1's kernel, not over any link."
live: {link: "h1:eth1", filter: "icmp", match: "request", label: "pinger", color: "#e8590c"}
tables:
  "h1: process tree":
    columns: [PID, PPID, command]
    rows:
      - ["1", "0", "tini"]
      - ["45", "1", "bash /pyite-init.sh"]
      - ["46", "45", "ping -D -i 5 192.168.2.10"]
simulate:
  - caption: The pinger, PID 46, sends one echo request every 5 seconds. Its parent, PID 45, waits for it to end.
    send:
      - {path: [h1, r1, h2], label: "echo request", color: "#e8590c"}
  - caption: "kill 46 asks the kernel to deliver signal 15, TERM, to PID 46. Nothing crosses the network: the signal stays inside h1."
  - caption: "ping gets TERM and exits at once, without writing a summary. No more requests leave h1, so the link goes quiet."
    tables: {"h1: process tree": {del: ["46"]}}
    ports: {h1:eth1: {text: "quiet", tone: muted}}
  - caption: "Its parent had nothing left to wait for, so bash /pyite-init.sh ends too. Only tini and the services remain: nothing will start the pinger again, and its log stops growing."
    tables: {"h1: process tree": {del: ["45"]}}
```

```show
title: "Find the pinger, stop it, check it's gone"
text: "Step through Task 3 in h1's terminal: read the process list, find the pinger's number, ask it to stop, look again."
simplifies: "ps output cut to tini, the set-up script and the pinger; your PIDs differ. The log check is left out."
scene: {type: terminal, host: "root@h1: /", prompt: "#", from: "shell-first-steps-users-processes, ps and pgrep on h1 (Part 3)"}
simulate:
  - caption: "ps lists each process with its number (PID) and its parent's number (PPID). The pinger is 46; its parent is the set-up script, 45."
    run:
      cmd: ps -o pid,ppid,user,etime,args
      out: |
        PID   PPID  USER     ELAPSED COMMAND
            1     0 root      1:16   /sbin/tini -- /usr/local/bin/nf-services
           45     1 root      1:16   bash /pyite-init.sh
           46    45 root      1:16   ping -D -i 5 192.168.2.10
      hl: {"ping -D -i 5 192.168.2.10": info}
  - caption: "pgrep finds processes by name: one ping, PID 46."
    run: {cmd: pgrep -l ping, out: "46 ping", hl: {"46": info}}
  - caption: "kill 46 asks the kernel to send the polite stop signal, number 15 (TERM). kill prints nothing when it works."
    run: {cmd: kill 46, out: ""}
  - caption: "pgrep again prints nothing: no process called ping is left. ping exited on the stop signal, and its parent script ended too."
    run: {cmd: pgrep -l ping, out: ""}
```

**Task 3.** Stop the background pinger on `h1`. Find its PID, then kill it, replacing `PID` with the number `pgrep` printed. The second `pgrep` checks that it's gone, and `tail -3` prints the log's last three lines:

```bash on:h1
pgrep -l ping
kill PID
pgrep -l ping
tail -3 /var/log/pinger.log
```

### What happened

`kill` asked the kernel to deliver signal `TERM` to that PID. `ping`, like most programs, exits cleanly when it gets `TERM`, so the second `pgrep` printed nothing: no process of that name is left. Its parent, `bash /pyite-init.sh`, had been waiting for it and ended too.

The log stays on disk but stops growing. The last three lines are the final replies before the kill, and if you run `tail -3` again later, you see the same three.

Two more tools, for when this isn't enough. If a process ignores `TERM`, `kill -9 PID` forces it. `pkill NAME` finds and kills by name in one step, which is convenient and dangerous, because it kills **every** process that matches.

<details class="deeper"><summary>Going deeper: the signals and process states you'll meet</summary>

The signals worth knowing by number, because logs and scripts use the numbers:

| Number | Name | Default effect | Typical use |
|---|---|---|---|
| 1 | `HUP` (hang-up) | exit | many daemons catch it and re-read their settings file instead |
| 2 | `INT` | exit | Ctrl+C |
| 9 | `KILL` | exit, cannot be caught | the last resort |
| 15 | `TERM` | exit | the polite default of `kill` |
| 19 / 18 | `STOP` / `CONT` | pause / resume | freezing a process from outside; Ctrl+Z sends a similar, catchable `TSTP` (20) |

When a process is ended by a signal, the shell reports its exit status as 128 plus the signal
number, so a script sees `143` for `TERM` and `130` for Ctrl+C.

`ps` and `top` also show each process's **state**: `R` running, `S` sleeping (waiting for something,
like the pinger between pings, which is almost every process almost all the time), `D` waiting on
the disk and not even interruptible by `KILL`, and `Z` **zombie**: finished, but its parent hasn't
yet collected its exit status. If a parent dies first, the kernel hands its children to PID 1,
which must collect them. That is why these containers run `tini` as PID 1: a normal program
started as PID 1 wouldn't, and zombies would pile up.

</details>

<details class="deeper"><summary>Going deeper: jobs in your own shell</summary>

A command followed by `&` runs in the **background** of your shell and gives you the prompt back. `jobs` lists them and `kill %1` stops job 1 without looking up its PID:

```bash on:h1
sleep 300 &
jobs
kill %1
```

```text
[1]+  Running                 sleep 300 &
```

The pinger was started with `setsid nohup ... &` so it would outlive the setup script and ignore the terminal closing; that is why only `ps` could find it, not `jobs`.

</details>

> **Think about it:** Why does `lldpd` run as its own user `lldpd` instead of as root, when it was started by root?

```quiz
question: "kill PID sends signal 15 (TERM) to the pinger. What happens to /var/log/pinger.log?"
choices:
  - text: "It stops growing but stays on disk with everything written so far"
    correct: true
    why: "kill ends the process; files it wrote are untouched."
  - text: "It's deleted with the process"
    why: "Files outlive the processes that write them."
  - text: "It keeps growing, because the parent restarts ping"
    why: "The parent script ended too, as the second pgrep showed."
```

```quiz
question: "Why does lldpd run as its own ordinary user, lldpd, instead of root?"
choices:
  - text: "So a bug in it can't do root's damage: it gets only that user's permissions"
    correct: true
    why: "The same rule protects /etc/shadow from a compromised web server."
  - text: "Ordinary users run faster"
    why: "Speed doesn't depend on the user; permissions do."
  - text: "Root can't send network packets"
    why: "Root can do anything; that's the danger."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check shell-first-steps-users-processes
```

## Security lens

- Anything that runs as root can do anything: a bug in a root process is a bug with full power. Daemons that can, drop to their own user, as `lldpd` does here.
- An attacker who can write `/etc/hosts` can send a name such as your bank's or your update server's to an address they choose, with no DNS involved.
- A hidden process (a miner, a reverse shell, a forgotten pinger) shows up in `ps`; unexplained processes and unexplained listeners are the first thing to check on a suspect machine.
- Notice it: `ps -o pid,user,args`, `ls -l /etc/hosts`, `id USER`.
- Stop it: give people ordinary accounts and `sudo` for single commands, keep settings files writable only by root, and run services as their own users.

## Further consideration

1. `kill -9` always works and plain `kill` sometimes does not. Why is it still better to try plain `kill` first?
2. The name `h2` resolves from `/etc/hosts` on `h1`. If someone edited that line to a wrong address, what would `ping h2` tell you about the network, and how would you notice the name was the problem?

## Reference

- [credentials(7)](https://man7.org/linux/man-pages/man7/credentials.7.html): users, groups, UIDs and how the kernel checks them (Concepts, Part 1)
- [passwd(5)](https://man7.org/linux/man-pages/man5/passwd.5.html): the fields of a line in `/etc/passwd` (Part 1)
- [path_resolution(7)](https://man7.org/linux/man-pages/man7/path_resolution.7.html): the permission checks on each directory of a path (Part 1 card)
- [pid_namespaces(7)](https://man7.org/linux/man-pages/man7/pid_namespaces.7.html): why a process whose parent is outside the container shows PPID 0 (Part 3)
- [ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html): `-c`, `-i` and `-D` (Parts 2 and 3)
- [RFC 791](https://www.rfc-editor.org/rfc/rfc791): the Internet Protocol, whose time to live each router lowers (Part 2)
- [chmod(1)](https://man7.org/linux/man-pages/man1/chmod.1.html): the permission letters (Concepts)
- [hosts(5)](https://man7.org/linux/man-pages/man5/hosts.5.html): the format of `/etc/hosts` (Part 2)
- [signal(7)](https://man7.org/linux/man-pages/man7/signal.7.html): `TERM`, `INT`, `KILL`, `HUP` and their numbers (Part 3)
- [capabilities(7)](https://man7.org/linux/man-pages/man7/capabilities.7.html): `CAP_NET_ADMIN`, `CAP_NET_RAW` and the others (Part 1 fold)
- [umask(2)](https://man7.org/linux/man-pages/man2/umask.2.html) and [inode(7)](https://man7.org/linux/man-pages/man7/inode.7.html): default permissions and the setuid, setgid and sticky bits (Concepts fold)
- [tini](https://github.com/krallin/tini): why a container's PID 1 must reap orphaned processes (Part 3 fold)
- [BusyBox command help](https://busybox.net/downloads/BusyBox.html): `vi`, `ps`, `pgrep`, `adduser`, `su` on the lab hosts
- [FRR: watchfrr and the daemons](https://docs.frrouting.org/en/latest/setup.html): which FRR daemons run and who restarts them (Part 3)
- [RFC 952](https://www.rfc-editor.org/rfc/rfc952): the original shared host table that `/etc/hosts` descends from (Part 2)
- [GNU Bash manual, §3.7.5 Exit Status](https://www.gnu.org/software/bash/manual/bash.html#Exit-Status): 128 + the signal number (signals fold)
- [proc_pid_stat(5), state field](https://man7.org/linux/man-pages/man5/proc_pid_stat.5.html): `R`, `S`, `D`, `Z` process states (signals fold)
- The lab host image's Dockerfile, `images/host/Dockerfile`: `ENTRYPOINT ["/sbin/tini", "--"]` (signals fold)
