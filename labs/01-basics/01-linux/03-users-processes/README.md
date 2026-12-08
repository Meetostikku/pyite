# Root, permissions, editing a file and processes

## Scenario

So far you have been root on `h1`, the user who may do anything. In this lab you see what an ordinary user may not do and why, read the permission string `ls -l` prints, edit a settings file with the `vi` editor so `h1` can reach `h2` by a name, and then hunt down the background job that has been pinging `h2` since the lab started, and stop it.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `h1` | Linux host (Alpine) | your machine | `eth1` `192.168.1.10/24`, gateway `192.168.1.1` |
| `r1` | FRRouting (FRR) router | joins the networks | `eth1` `192.168.1.1/24`, `eth2` `192.168.2.1/24` |
| `h2` | Linux host (Alpine) | a small server | `eth1` `192.168.2.10/24`, gateway `192.168.2.1` |

## Concepts for this lab

### Users, groups and root

Linux was built for many people sharing one computer, so every file and every running program belongs to a **user**. Each user has a name and a number, the user identifier (UID), and belongs to one or more **groups**, each with a group identifier (GID). The kernel only looks at the numbers.

One user is special: **root**, UID 0. The kernel skips almost every permission check for root. That is why network settings need root: changing an address or a route changes the machine for everybody.

On your own Linux laptop or server you log in as an ordinary user and borrow root for one command at a time with **`sudo`** (substitute user, do): `sudo ip link set eth2 up` runs just that command as root, after checking that you are allowed. The PYITE virtual machine (VM) works this way, which is why the lab commands in the **Verify** sections read `sudo labctl ...`. The lab hosts are small and have no `sudo`: their terminals are already root, which is fine for a throwaway lab and wrong for a real server.

### Permissions: read, write, execute, for three kinds of people

Each file carries three sets of three permissions, shown by `ls -l` as ten characters:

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

The kernel checks them in order: if you are the owner, it uses the owner's three letters; else if you are in the file's group, the group's; else the last three. `chmod` (change mode) sets them, for example `chmod +x script.sh` to make a script runnable (lab 7).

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

A **process** is a program while it runs. The same program file, `/bin/ping`, can run as many processes at once. Each process has a process identifier (PID), a parent (the process that started it, whose number is the parent process identifier, PPID), an owner, and the command line it was started with. Process 1 is the first one started; in a container it starts everything else.

```mermaid
flowchart TD
  T["PID 1<br/>tini"] --> S["nf-services<br/>starts the listeners"]
  T --> I["bash /pyite-init.sh<br/>the lab's setup script"]
  I --> P["ping -D -i 5 192.168.2.10<br/>the background pinger"]
  S --> W["python3 web server<br/>port 80"]
```

You stop a process by sending it a **signal**, a small numbered message from the kernel. `kill PID` sends signal 15, `TERM` (terminate): "please finish and exit". Ctrl+C sends signal 2, `INT` (interrupt). `kill -9 PID` sends `KILL`, which the process cannot catch or refuse; it is the last resort, because the program gets no chance to clean up.

### Services and their logs on full Linux systems

Long-running background programs (a web server, a routing daemon) are called **services** or **daemons**. On most full Linux distributions a manager called systemd starts them in order, restarts them if they crash, and collects their logs: `systemctl status NAME` shows a service and `journalctl -u NAME` its log. The lab containers do not run systemd: `h1`'s services are started by a short script, and FRR's daemons by its own `watchfrr`. You will find them with `ps` either way, which works everywhere.

## Before you start

- `basics-linux-files-and-pipes`: `cat`, `grep`, pipes and `tail -f /var/log/pinger.log`.

## Part 1 — Who may do what

### The idea

Permissions protect the machine from mistakes as much as from attackers. The file that holds password hashes, `/etc/shadow`, is unreadable to ordinary users, so a compromised web server running as an ordinary user cannot copy it. To see that protection, you need an ordinary user to try with.

### See it

`id` prints who you are, by name and number:

```bash on:h1
id
```

```text
uid=0(root) gid=0(root) groups=0(root),0(root),1(bin),2(daemon),3(sys),4(adm),6(disk),10(wheel),11(floppy),20(dialout),26(tape),27(video)
```

UID 0: root. Now compare two files that both describe users:

```bash on:h1
ls -l /etc/passwd /etc/shadow
```

```text
-rw-r--r--    1 root     root          1231 Dec  7 03:34 /etc/passwd
-rw-r-----    1 root     shadow         542 Dec  7 03:34 /etc/shadow
```

`/etc/passwd` lists users and anyone may read it (`r` for others); `/etc/shadow` holds the password hashes and others get nothing (`---`).

**Task 1.** Make an ordinary user called `learner`, without a password. `adduser -D` (don't assign a password) does it; the account can't log in on its own, but root can switch to it:

```bash on:h1
adduser -D learner
id learner
tail -1 /etc/passwd
```

```text
uid=1000(learner) gid=1000(learner) groups=1000(learner)
learner:x:1000:1000:Linux User,,,:/home/learner:/bin/sh
```

```show
title: "The kernel checks /etc/shadow for learner"
text: "Simulated: the three questions the kernel asks when learner (UID 1000) opens /etc/shadow (-rw-r----- root shadow)."
tables:
  "kernel: permission check":
    columns: [question, answer, letters used]
    rows: []
simulate:
  - caption: cat, running as learner, asks the kernel to open /etc/shadow for reading.
    ports: {h1:eth1: {text: "uid 1000", tone: info}}
  - caption: Is learner UID 0, root? No, so the kernel really checks.
    tables: {"kernel: permission check": {set: [["root?", "no", "-"]]}}
  - caption: Is learner the owner, root? No. Then the owner's letters rw- don't apply.
    tables: {"kernel: permission check": {set: [["owner?", "no", "-"]]}}
  - caption: Is learner in group shadow? No. The group's r-- doesn't apply either.
    tables: {"kernel: permission check": {set: [["in group?", "no", "-"]]}}
  - caption: So the last three letters, ---, decide. No r, so the kernel refuses and cat prints Permission denied.
    tables: {"kernel: permission check": {set: [["others", "---", "denied"]]}}
    ports: {h1:eth1: {text: "Permission denied", tone: bad}}
```

**Predict.** `su learner -c "COMMAND"` runs one command as `learner` (root needs no password to do this). Which of these will work as `learner`: reading `/etc/hosts`, reading `/etc/shadow`, writing `/etc/hosts`, bringing up an interface?

```bash on:h1
su learner -c "id; cat /etc/shadow"
su learner -c "head -1 /etc/hosts"
su learner -c "echo hi > /etc/hosts"
su learner -c "ip link set eth2 up"
```

```text
cat: can't open '/etc/shadow': Permission denied
uid=1000(learner) gid=1000(learner) groups=1000(learner)
127.0.0.1	localhost
sh: can't create /etc/hosts: Permission denied
RTNETLINK answers: Operation not permitted
```

### What happened

`learner` is UID 1000, not the owner of `/etc/shadow` and not in group `shadow`, so the kernel used the last three letters, `---`, and refused. `/etc/hosts` gives others `r--`: reading worked, writing did not. The last refusal came from the kernel's network code, not from a file: changing interfaces needs root's network administration powers, whatever the file permissions. (The `id` line printed after the error only because errors and normal output reach the screen by separate paths.)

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

Sooner or later you must change a settings file by hand on a machine with no graphical editor. The editor you can count on finding on every Linux and Unix system, including this small one, is **vi**. Many systems also have **nano**, which shows its keys at the bottom of the screen and is easier to start with: `nano FILE`, type, Ctrl+O to save, Ctrl+X to quit. The lab hosts don't have nano, so you learn the few vi keys you need.

```mermaid
flowchart LR
  B["cp FILE FILE.bak"] --> E["vi FILE"]
  E --> C["cat FILE<br/>check it"]
  C --> T["test: ping web"]
```

### vi in five keys

vi has **modes**. It opens in *command mode*, where keys are commands, not text. You press `i` to *insert* text, and `Esc` to go back.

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

`/etc/hosts` maps names to addresses, one line each: an address, spaces or a Tab, then one or more names. Linux checks it before it asks the Domain Name System (DNS). Look at it:

```bash on:h1
cat /etc/hosts
```

```text
127.0.0.1	localhost
::1	localhost ip6-localhost ip6-loopback
fe00::0	ip6-localnet
ff00::0	ip6-mcastprefix
ff02::1	ip6-allnodes
ff02::2	ip6-allrouters
172.20.20.8	h1
3fff:172:20:20::8	h1
172.20.20.9	h2
3fff:172:20:20::9	h2
172.20.20.14	r1
3fff:172:20:20::e	r1
172.20.20.8	h1
3fff:172:20:20::8	h1
```

PYITE already wrote names for every node, but with their **management** addresses (`172.20.20.x`, on `eth0`). Your numbers may differ. So `ping h2` works, but it goes over the management network, not through `r1`: that name is no use for watching lab traffic.

```show
title: "ping web: a name lookup, then packets through r1"
text: "Live mode shows your ping web on h1–r1 once Task 2 is done. Simulate shows the lookup first."
live: {link: "h1:eth1", filter: "icmp", match: "request|reply", label: "ping web", color: "#e8590c"}
tables:
  "h1: /etc/hosts lookup":
    columns: [name, address, network]
    rows:
      - [h2, "172.20.20.x", management]
simulate:
  - caption: Today the name h2 leads to h2's management address, on eth0, a network that never crosses r1.
  - caption: You add the line 192.168.2.10 web. Linux reads /etc/hosts before it asks DNS.
    tables: {"h1: /etc/hosts lookup": {set: [[web, "192.168.2.10", lab]]}}
  - caption: ping web finds 192.168.2.10 and sends its echo request through the gateway r1.
    send:
      - {path: [h1, r1, h2], label: "echo request", color: "#e8590c"}
  - caption: h2 replies. r1 lowered the request's TTL by one, so h2 saw 63, and the reply arrives with ttl=63.
    send:
      - {path: [h2, r1, h1], label: "echo reply ttl=63", color: "#c2255c"}
```

**Predict.** If you add a line `192.168.2.10 web`, will `ping web` cross `r1`? How could the `ttl=` in ping's output tell you?

**Task 2.** Give `h2`'s lab address the name `web`: open `/etc/hosts` in vi, add the line `192.168.2.10 web` at the end, save, and ping the name.

```bash on:h1
vi /etc/hosts
```

In vi: press `G` (last line), `o` (new line), type `192.168.2.10 web`, press `Esc`, type `:wq` and Enter. Then:

```bash on:h1
tail -2 /etc/hosts
ping -c2 web
```

If vi ever confuses you, press `Esc` twice, type `:q!` and Enter, and start again: nothing is saved until `:w`.

### What happened

`ping web` looked the name up in `/etc/hosts`, found `192.168.2.10`, and sent its packets through `r1`: the replies show `ttl=63`, one less than the 64 `h2` started with, because one router passed them on. Any program on `h1` that uses a name (`curl http://web/`, `ssh`) now gets the same answer. Editing `/etc/hosts` is the oldest form of name resolution there is; the Internet used one shared hosts file until DNS replaced it in the 1980s.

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
    why: "The name now points at the lab address, so traffic goes through r1, not the management network."
  - text: "h2 is 63 hops away"
    why: "TTL counts down from the sender's start value (64 here); 63 means one router."
  - text: "DNS answered the name"
    why: "Linux checks /etc/hosts before DNS, and that's where it found web."
```

## Part 3 — Finding and stopping a process

### The idea

A process you forgot, or one that should not be there, can fill a disk with logs, hold a port another program needs, or quietly send traffic. You find it by name with `ps` or `pgrep`, read its PID, and stop it with `kill`. The background pinger from lab 2 is your target.

### See it

`ps` lists processes. `-o` picks the columns:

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

Every column is something you have met: `PID`, its parent `PPID`, the owning `USER` (note `lldpd`, a daemon running as its own ordinary user so a bug in it can't do root's damage), `ELAPSED` time since it started, and the full command line. The listeners (`socat`, `python3`, `iperf3`) are the services lab 6 talks to. Your PIDs will differ.

`pgrep` finds PIDs by name, and `-l` adds the name:

```bash on:h1
pgrep -l ping
```

```text
46 ping
```

`top` shows the same list sorted by how busy each process is, refreshed every few seconds; press `q` to leave it. On `r1`, `ps` shows FRR's daemons: `zebra`, which writes routes into the kernel, `mgmtd`, `staticd`, and `watchfrr`, which restarts any that die. Later labs add `ospfd`, `bgpd` and others to that list.

```bash on:r1
ps
```

```show
title: "kill sends TERM to the pinger"
text: "Live mode animates the pinger's real pings on h1–r1 every 5 seconds: after Task 3 they stop. Simulate walks the process tree."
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
  - caption: kill 46 asks the kernel to deliver signal 15, TERM, to PID 46.
    ports: {h1:eth1: {text: "TERM → 46", tone: warn}}
  - caption: ping gets TERM and exits at once, without writing a summary. No more requests leave h1.
    tables: {"h1: process tree": {del: ["46"]}}
    ports: {h1:eth1: {text: "quiet", tone: muted}}
  - caption: Its parent had nothing left to wait for, so bash /pyite-init.sh ends too. Only tini and the services remain.
    tables: {"h1: process tree": {del: ["45"]}}
```

**Predict.** `kill` asks a process to exit with signal 15. After you kill the pinger, what will `tail -f /var/log/pinger.log` show?

**Task 3.** Stop the background pinger on `h1`. Find its PID, then kill it, replacing `PID` with the number:

```bash on:h1
pgrep -l ping
kill PID
pgrep -l ping
tail -3 /var/log/pinger.log
```

### What happened

`kill` asked the kernel to deliver signal `TERM` to that PID. `ping`, like most programs, exits cleanly when it gets `TERM`, and the second `pgrep` found nothing. Its parent, `bash /pyite-init.sh`, had been waiting for it and ended too. The log stays on disk but stops growing: the last lines are the final replies before the kill. If a process ignores `TERM`, `kill -9 PID` forces it; and `pkill NAME` kills by name in one step, which is convenient and dangerous, because it kills **every** match.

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
labctl check basics-linux-users-processes
```

## Security lens

- Anything that runs as root can do anything: a bug in a root process is a bug with full power. Daemons that can, drop to their own user, as `lldpd` does here.
- An attacker who can write `/etc/hosts` can send a name such as your bank's or your update server's to an address they choose, with no DNS involved.
- A hidden process (a miner, a reverse shell, a forgotten pinger) shows up in `ps`; unexplained processes and unexplained listeners are the first thing to check on a suspect machine.
- Notice it: `ps -o pid,user,args`, `ls -l /etc/hosts`, `id USER`.
- Stop it: give people ordinary accounts and `sudo` for single commands, keep settings files writable only by root, and run services as their own users.

## Further consideration

1. `kill -9` always works and plain `kill` sometimes does not. Why is it still better to try plain `kill` first?
2. Every node in this lab is reachable by name over the management network. What would go wrong in a lab if you tested a change with `ping h2` instead of `ping 192.168.2.10`?

## Reference

- [credentials(7)](https://man7.org/linux/man-pages/man7/credentials.7.html): users, groups, UIDs and how the kernel checks them (Concepts, Part 1)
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
