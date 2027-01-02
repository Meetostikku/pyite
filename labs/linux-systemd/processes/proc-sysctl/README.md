# /proc and kernel parameters with sysctl

## Introduction

**What it is, and the problem it solves.** The kernel knows everything about every process: which command started it, what it was told at start-up, which files it has open. It also has adjustable settings, such as whether to forward packets or answer a ping. Both live in the kernel's own memory, where ordinary programs can't look. Linux shows them as files under `/proc`, a folder that exists only in memory: reading a file there asks the kernel, and writing one of its settings changes the running kernel at once. `sysctl` is the command for those settings, and a file in `/etc/sysctl.d` makes a change last.

**Where it came from.** Tom Killian described the idea in "Processes as Files", at the USENIX (the Advanced Computing Systems Association) conference in Salt Lake City in June 1984. In the Eighth Edition of Unix, a debugger could open, read and write a process with the ordinary file calls, and only the process's owner got permission ([proc(4), Eighth Edition](http://man.cat-v.org/unix_8th/4/proc)). Concepts follows the idea on to Plan 9 and to Linux.

The name sysctl and its system call came from 4.4BSD, a Unix from Berkeley (sysctl(2), "History"). Linux once offered two doors to the same values: a system call copied from 4.4BSD, and the files. Using the system call was long discouraged, and Linux 5.5 removed it, so only the files remain ([sysctl(2)](https://man7.org/linux/man-pages/man2/sysctl.2.html)).

**Where this lab fits.** This is the last of four labs in the `systemd-processes` series. You already read `/proc/PID/status` in `systemd-processes-ps-signals`; here you read a process's whole story and change a kernel setting for good. After it, the services series starts with `systemd-units-services`, and the reading `systemd-reading-devices` shows `/proc`'s sister, `/sys`.

## Before you start

- `systemd-processes-ps-signals`: process identifiers, and the kernel's status file for each process, `/proc/PID/status`. The text calls it "lab 1".
- `basics-linux-files-and-pipes`: `cat`, `tr` and pipes.

From the primer on processes, you should know that a new process starts as a copy of its parent (fork) and then loads its own program (exec).

## Scenario

Two requests reached you about `srv1`. The monitoring team asks which port `exporter` was told to use, and nobody kept a note. The security team wants `srv1` to stop answering pings, today and after every restart.

Both answers live in the same place: `/proc`, the folder where the kernel shows what it knows about every process and lets you change its own settings. In this lab you read a process's life story there, change a kernel setting on the running system with `sysctl`, and make the change last.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN), used to ping `srv1` | `eth1` `192.168.1.20/24` |

**What's real here.** `srv1` and `ws1` are containers, not separate computers. They share one Linux kernel: the kernel of the lab's virtual machine (VM). That changes three things in this lab:

- `/proc/PID` shows only `srv1`'s own processes, but whole-system files such as `/proc/uptime` and `/proc/loadavg` describe the whole VM. That is why `top` in an earlier lab said the system had been up for 5 days though `srv1` started minutes ago.
- Only the `net.` kernel settings belong to `srv1` alone. Most others are shared by every lab on the VM, so this lab changes only a `net.` setting (Concepts explains why).
- Part 3 doesn't reboot `srv1`. It reruns the one service that applies the settings at boot, which does the same work a real boot would.

`exporter` and its "token" were made for this lab; the token is not a real secret.

## Concepts for this lab

### /proc is the kernel talking

Nothing under `/proc` is stored on a disk. It is a **pseudo-file system** (proc(5)). When a program reads a file there, the kernel writes the answer on the spot from its own tables. That is why `ls -l` shows most of the files as 0 bytes long, yet `cat` prints pages.

**Why show processes as files?** The facts about a process live in the kernel's own memory, where ordinary programs can't look. The lesson's framing of the problem: each new question would need a new system call, and a new tool that knows it. In 1984 Tom Killian described another way: give each process a file, and let the ordinary file calls read it.

Bell Labs' next system, Plan 9, pushed the idea further, with a folder of small text files for each process. Its authors gave the reason: files come with agreed rules for naming, protection and access, and everyone already understands them ([Pike and others, "Plan 9 from Bell Labs"](https://9p.io/sys/doc/9.html)).

That's what you benefit from today. Any tool that reads text can inspect a process, and ordinary file permissions decide who may look. The cost is translation. The kernel turns its numbers into text, and every program that wants a number has to turn it back.

Three kinds of thing live there:

| Where | What | Example on `srv1` |
|---|---|---|
| `/proc/PID/` | one folder per process, named by its process identifier (PID) | `/proc/106/` is `exporter` |
| `/proc/loadavg`, `/proc/meminfo`, `/proc/uptime` | the whole system | `cat /proc/loadavg` |
| `/proc/sys/` | the kernel's adjustable settings, its **parameters** | `/proc/sys/net/ipv4/icmp_echo_ignore_all` |

### Inside /proc/PID

Each process folder holds files that answer one question each. These are the ones you will use (proc_pid_cmdline(5), proc_pid_environ(5), proc_pid_fd(5) and the rest of proc(5)):

| File | Question it answers |
|---|---|
| `cmdline` | which command and arguments started it |
| `environ` | the environment variables it started with |
| `cwd`, `exe` | links to its working directory and the program file it runs |
| `fd/` | one link per open file descriptor: what it has open |
| `status` | state, parent, user, signal masks, memory (lab 1) |
| `limits` | its resource limits, such as the most files it may open |

`cmdline` and `environ` separate their entries with zero bytes, not spaces or new lines, because an argument may itself contain a space. `tr '\0' '\n'` turns them into lines.

`environ` is a snapshot. It holds the variables the program had at `exec`, the moment it was loaded (the primer's fork-then-exec). A program that changes its own variables later doesn't change the file.

That matters when you investigate. The file answers "what was this program told when it started?", not "what does it believe now?". For a wrong setting passed by a forgotten start-up script, the first question is the right one. If a program's behavior and its file disagree, the program may have read a configuration file since.

### Kernel parameters and sysctl

The files under `/proc/sys` are the kernel's tuning knobs: how much memory to keep free, whether to forward packets between interfaces, whether to answer a ping. Each is a small text value.

**Why have knobs at all?** The kernel's authors can't know what your machine is for. A router must forward packets between interfaces; an office server shouldn't. If such choices were fixed in the source code, each change would mean building a new kernel and restarting. The kernel's own documentation calls sysctl a means of configuring certain aspects of the kernel at run-time ([Documentation for /proc/sys](https://docs.kernel.org/admin-guide/sysctl/index.html)).

The command you use in this lab is a convenience on top of the files. The danger is the same as the benefit: a change takes effect at once, on a live machine, with no "are you sure?".

`sysctl` reads and writes them by a dotted name made from the path (sysctl(8)). Drop `/proc/sys/` and turn the slashes into dots: `/proc/sys/net/ipv4/icmp_echo_ignore_all` is `net.ipv4.icmp_echo_ignore_all`. `sysctl -a` lists all of them, 1086 on `srv1`.

A change made with `sysctl -w` (or by writing to the file) lasts only until the kernel stops. For a value that survives a restart, put a line in a file under `/etc/sysctl.d/` whose name ends in `.conf`. At every boot, `systemd-sysctl.service` reads all such files and applies them (systemd-sysctl.service(8), sysctl.d(5)).

### Which settings belong to whom

Most networking parameters, the `net.` ones, belong to a **network namespace**. That is the kernel's way of giving each container its own private copy of the network settings. So `srv1` can change its value without touching `ws1` or the VM.

Most other parameters, the `kernel.` and `vm.` ones such as `vm.swappiness`, belong to the one shared kernel. A privileged container that writes them changes them for the whole VM, every lab included. So this lab changes only a `net.` parameter. On a real server, `vm.swappiness` and `kernel.pid_max` are tuned the very same way.

## Part 1 — A process's life story in /proc/PID

### The idea

Programs are often started by scripts nobody remembers, with their settings passed in environment variables. Long after the script is gone, the kernel still holds the process's command line and the environment it started with. You only need to know where to read them.

```show
title: "Reading exporter's environment through /proc"
text: "Step through four files in exporter's /proc folder, ending with the environment it was started with."
simplifies: "Output from this lab's run, trimmed: the fd list and limits are cut, and grep keeps only the EXPORTER lines of the environment."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "systemd-processes-proc-sysctl, /proc/106 on srv1 (this lab's run)"}
simulate:
  - caption: "The cmdline file holds the command line, with zero bytes between the words; tr turns them into spaces. bash was asked to run the script."
    run:
      cmd: "p=$(pgrep -x exporter); tr '\\0' ' ' < /proc/$p/cmdline; echo"
      out: "/bin/bash /usr/local/bin/exporter"
      hl: {"/usr/local/bin/exporter": info}
  - caption: "The exe link always names the real program file: the shell, interpreting the script. Its open files 0, 1 and 2 (file descriptors) point at /dev/null: exporter has nowhere to talk to."
    run:
      cmd: ls -l /proc/$p/exe /proc/$p/fd
      out: |
        lrwxrwxrwx 1 root root 0 Dec 15 16:36 /proc/106/exe -> /usr/bin/bash
        /proc/106/fd:
        lr-x------ 1 root root 64 Dec 15 16:36 0 -> /dev/null
        l-wx------ 1 root root 64 Dec 15 16:36 1 -> /dev/null
        l-wx------ 1 root root 64 Dec 15 16:36 2 -> /dev/null
      hl: {"/usr/bin/bash": info}
  - caption: "The environ file holds the environment from the moment the program started (exec), as NAME=value entries with zero bytes between them. tr turns each zero into a new line, and grep keeps the EXPORTER ones. The port is 9105. The token is there too: anyone who can read this file can read it, which is why environ is readable by its owner and root only."
    run:
      cmd: "tr '\\0' '\\n' < /proc/$p/environ | grep EXPORTER"
      out: |
        EXPORTER_TOKEN=lab-token-not-a-secret
        EXPORTER_PORT=9105
      hl: {"EXPORTER_PORT=9105": ok, "EXPORTER_TOKEN": warn}
```

Start by looking at `exporter` from every side. The commands find its PID once, keep it in a variable, and then read four files in its `/proc` folder:

```bash on:srv1
p=$(pgrep -x exporter)
tr '\0' ' ' < /proc/$p/cmdline; echo
ls -l /proc/$p/cwd /proc/$p/exe /proc/$p/fd
grep -E 'Max open files|Max processes' /proc/$p/limits
```

| Piece | What it does |
|---|---|
| `pgrep -x exporter` | prints the PID of the process whose name is exactly (`-x`) `exporter` |
| `p=$( … )` | stores that output in the shell variable `p`, so `/proc/$p` is `/proc/106` |
| `tr '\0' ' ' < /proc/$p/cmdline` | feeds `cmdline` to `tr`, which turns each zero byte into a space |
| `; echo` | adds the new line that `cmdline` doesn't end with, so your prompt starts on a fresh line |
| `ls -l … cwd … exe … fd` | lists the links in long form (`-l`), so each shows where it points after `->` |
| `grep -E 'A\|B' …/limits` | prints only the lines that match `Max open files` or (`\|`, with `-E` for extended patterns) `Max processes` |

```text
/bin/bash /usr/local/bin/exporter
lrwxrwxrwx 1 root root 0 Dec 15 16:36 /proc/106/cwd -> /
lrwxrwxrwx 1 root root 0 Dec 15 16:36 /proc/106/exe -> /usr/bin/bash
/proc/106/fd:
lr-x------ 1 root root 64 Dec 15 16:36 0 -> /dev/null
l-wx------ 1 root root 64 Dec 15 16:36 1 -> /dev/null
l-wx------ 1 root root 64 Dec 15 16:36 2 -> /dev/null
lr-x------ 1 root root 64 Dec 15 16:36 255 -> /usr/local/bin/exporter
Max processes             unlimited            unlimited            processes
Max open files            1048576              1048576              files
```

Read it top to bottom:

- **Command line:** `bash` was asked to run the script `/usr/local/bin/exporter`.
- **`cwd -> /`:** the process works in the root folder.
- **`exe -> /usr/bin/bash`:** what really runs is the shell, interpreting the script. `exe` always names the real program file.
- **`fd`:** descriptors 0, 1 and 2 are input, output and errors. All three point at `/dev/null`: the lab started `exporter` with nowhere to talk to. Bash keeps the script itself open on descriptor 255 while it reads it.
- **`limits`:** each line has the limit's name, its soft limit, its hard limit and the unit (proc_pid_limits(5)). Here `exporter` may run any number of processes and open up to 1048576 files.

**Predict.** `exporter` listens on no port at all (its script says so). Where could the port it was configured with still be recorded?

**Task 1.** Find the port `exporter` was started with and write it into `/root/answers/exporter-port`.

The command prints the environment one variable per line and keeps only the lines that mention `EXPORTER`.

```bash on:srv1
tr '\0' '\n' < /proc/$(pgrep -x exporter)/environ | grep EXPORTER
```

Type your answer line yourself, your answer in place of `PORT`: `echo PORT > /root/answers/exporter-port`

### What happened

```text
EXPORTER_TOKEN=lab-token-not-a-secret
EXPORTER_PORT=9105
```

The start-up script passed two variables, a port and a token, and the kernel kept both with the process. The port is 9105: that is the number for the answer file.

`environ` is the snapshot from the moment of `exec`, which is exactly what you needed: the settings it started with. The rest of the list (filtered out by `grep`) is what the lab container passes to every program, such as `PATH` and `HOME`.

Note the token. A password in an environment variable is readable by anyone who can read this file. That is why the file is mode 400: readable by the process's owner and root only. As bob, `cat` of that file prints `Permission denied`.

The protection is thinner than it looks, though. systemd's manual advises against passing secrets this way, because the environment is handed down from process to process and generally isn't treated as something to protect ([systemd.exec(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html), under its environment settings). Every helper a program starts gets a copy by default, whether it needs the password or not.

```quiz
question: "A program changes one of its environment variables an hour after it starts. What does /proc/PID/environ show for it?"
choices:
  - text: "Probably the value at start: the file shows the environment as the program received it at exec"
    correct: true
    why: "proc_pid_environ(5) describes the initial environment; later changes in the program's own memory needn't appear."
  - text: "Always the new value, because /proc is live"
    why: "The file is generated live, but from the area that held the environment at exec time."
  - text: "Nothing, because the file is emptied once read"
    why: "Reading it changes nothing; you can read it as often as you like."
```

## Part 2 — Changing the running kernel: sysctl -w

### The idea

`ping` sends Internet Control Message Protocol (ICMP) echo requests, and a host normally sends an echo reply to each. The parameter `net.ipv4.icmp_echo_ignore_all` decides whether `srv1`'s kernel replies. At 0 it answers every echo request; at 1 it ignores them all (the kernel's ip-sysctl documentation). It is a `net.` parameter, so it applies to `srv1`'s network namespace only.

**Why does every host answer a stranger's ping?** Because the Internet's rules ask it to. The Internet Protocol was never meant to be completely reliable, and its control messages exist to report problems in the network ([Request for Comments (RFC) 792](https://www.rfc-editor.org/rfc/rfc792.html)). The 1989 requirements for hosts then say that every host must answer echo requests ([RFC 1122 §3.2.2.6](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.2.2.6)). If only some hosts answered, silence would tell you nothing, and that's precisely what you give up when you turn the answer off.

The same section records what it calls a passionate debate about pings sent to everyone on a network at once: a handy test to some, an easy way to flood the network to others. It lets hosts choose. Linux chose caution: a separate parameter, on by default, ignores those broadcast pings, while ordinary ones are answered (the kernel's ip-sysctl documentation).

The card below is live: press **▶ Live**, then run **Ping srv1 from ws1** in **Tests**, and each packet on `srv1`'s `eth1` moves across the topology. **▶ Simulate** shows what you should see while the parameter is still 0.

```show
title: "Pings from ws1 to srv1, live"
text: "Live: run Ping srv1 from ws1 in Tests. Simulate shows the exchange while the parameter is 0: a reply for each request."
live:
  link: srv1:eth1
  filter: ICMP
simulate:
  - {from: ws1, to: srv1, label: "echo request", color: "#e8590c", every: 1, count: 3}
  - {from: srv1, to: ws1, label: "echo reply", color: "#c2255c", at: 0.8, every: 1, count: 3}
```

**Predict.** After you set the parameter to 1, which packets will the live card still show: requests, replies, both or neither?

**Task 2.** Make `srv1` ignore pings now, then ping it from `ws1` (or run **Ping srv1 from ws1** in **Tests** with the card running).

On `srv1` you read the value, change it, and read it again through the file:

| Command | What it does |
|---|---|
| `sysctl net.ipv4.icmp_echo_ignore_all` | prints the current value |
| `sysctl -w net.ipv4.icmp_echo_ignore_all=1` | writes (`-w`) a new value into the running kernel |
| `cat /proc/sys/net/ipv4/icmp_echo_ignore_all` | reads the same value straight from its file |

On `ws1`, `ping -c2 -W1` sends two (`-c2`) echo requests and waits at most one second (`-W1`) for each reply (ping(8)). The last line reads `ws1`'s own copy of the parameter.

```bash on:srv1
sysctl net.ipv4.icmp_echo_ignore_all
sysctl -w net.ipv4.icmp_echo_ignore_all=1
cat /proc/sys/net/ipv4/icmp_echo_ignore_all
```

```bash on:ws1
ping -c2 -W1 192.168.1.10
sysctl net.ipv4.icmp_echo_ignore_all
```

### What happened

```text
net.ipv4.icmp_echo_ignore_all = 0
net.ipv4.icmp_echo_ignore_all = 1
1
2 packets transmitted, 0 received, 100% packet loss, time 1033ms
net.ipv4.icmp_echo_ignore_all = 0
```

The first three lines are `srv1`: the value was 0, `sysctl -w` set it to 1, and the file read 1 at once. `sysctl` and the file are two views of one value, so they always agree.

The ping line is `ws1`: 2 requests sent, 0 replies back, so 100% lost. The live card kept showing requests arriving from `ws1` and no replies. The packets still reach `srv1`; its kernel just doesn't answer. The last line shows `ws1` still at 0, since the setting lives in `srv1`'s network namespace.

Nothing was written to disk, though. The change is in the running kernel only, and the container's next start would bring back 0. Part 3 fixes that.

Ignoring pings hides `srv1` from a casual sweep, but it is no protection: every port still answers. It also makes your own troubleshooting harder.

```show
title: "sysctl -w on srv1, then pings from ws1"
text: "Step through Task 2's commands: read the value, change it, read it through its file, then ping from ws1."
simplifies: "Output from this lab's run; the ping lines before its summary are left out."
scene: {type: terminal, host: "srv1 and ws1", prompt: "#", from: "systemd-processes-proc-sysctl, sysctl and ping on srv1 and ws1 (this lab's run)"}
simulate:
  - caption: "On srv1: the parameter is 0, so the kernel answers every ping (echo request)."
    run: {cmd: sysctl net.ipv4.icmp_echo_ignore_all, out: "net.ipv4.icmp_echo_ignore_all = 0", hl: {"= 0": info}}
  - caption: "sysctl -w writes 1 into the running kernel, and the file under /proc/sys reads 1 at once: they are two views of one value."
    run:
      cmd: "sysctl -w net.ipv4.icmp_echo_ignore_all=1; cat /proc/sys/net/ipv4/icmp_echo_ignore_all"
      out: |
        net.ipv4.icmp_echo_ignore_all = 1
        1
      hl: {"= 1": warn}
  - caption: "On ws1: two pings (echo requests), no replies. The requests still reach srv1, as the live card shows; srv1's kernel just doesn't answer."
    run: {cmd: "ping -c2 -W1 192.168.1.10", out: "2 packets transmitted, 0 received, 100% packet loss, time 1033ms", hl: {"0 received": bad}}
  - caption: "ws1's own copy is still 0: a network setting (net.) belongs to each container's own network stack, its network namespace. Nothing was written to disk, so srv1's next start brings back 0."
    run: {cmd: sysctl net.ipv4.icmp_echo_ignore_all, out: "net.ipv4.icmp_echo_ignore_all = 0", hl: {"= 0": ok}}
```

```quiz
question: "srv1 has icmp_echo_ignore_all = 1. ws1's pings get no reply. What does that prove about the network between them?"
choices:
  - text: "Nothing: the requests may arrive fine, srv1 simply doesn't answer"
    correct: true
    why: "The live card showed requests reaching srv1; a missing reply here is the kernel's choice, not a broken path."
  - text: "The link between ws1 and srv1 is down"
    why: "A capture on srv1:eth1 still sees the requests, so the link works."
  - text: "ws1 ignores the replies"
    why: "No replies are sent; ws1's own setting is still 0."
```

## Part 3 — Making it last: /etc/sysctl.d

### The idea

A parameter set at run time is gone at the next boot, often months later, when nobody remembers it. Write it into a file in `/etc/sysctl.d/` instead, and `systemd-sysctl` applies it at every boot.

There can be many such files, and two can disagree. The rule is simple (sysctl.d(5)):

- The files are read in order of their names, whatever folder they are in.
- When two files set the same parameter, the one read **last wins**.

So a file named `99-…` beats a file named `90-…`. That is why these file names start with numbers.

**Why a folder of small files, and not one big one?** Because more than one party has something to say. The distribution ships its defaults, a package adds a setting it needs, and you add yours. In a single shared file, an upgrade would have to edit your text or overwrite it.

So the folders are divided: packages install under the system's own folders, and the one under /etc is reserved for you, the local administrator. The manual even suggests number ranges, 10 to 40 for files that packages ship and 60 to 90 for yours, so that yours come later and win (sysctl.d(5)). The cost is that no single file tells the whole story, which is what this Part is about.

<details class="deeper"><summary>Going deeper: a setting that is correct and still missing after boot</summary>

Some parameters exist only while a certain kernel module is loaded, and many modules load on demand, later than the boot step that applies these files. When that step meets a parameter that doesn't exist yet, it notes the fact only in its debug-level log and doesn't report a failure. So a correct file can have no effect, with no visible error.

The manual page suggests two cures: a device rule that applies the setting when the module arrives, or loading the module early (sysctl.d(5)). The lesson for any setting is the same: after a restart, read the value back instead of trusting the file.

</details>

`srv1` already has a file the previous administrator left. List the folders (`/usr/lib/sysctl.d` holds the distribution's own files) and read it:

```bash on:srv1
ls /etc/sysctl.d /usr/lib/sysctl.d
cat /etc/sysctl.d/99-local.conf
```

**Predict.** If you add `/etc/sysctl.d/90-no-ping.conf` with the setting at 1 and leave `99-local.conf` as it is, what value will `srv1` have after a boot?

Step through the card to check your prediction:

```show
title: "systemd-sysctl reads the files in name order; the last setting wins"
text: "Step through adding 90-no-ping.conf beside the old 99-local.conf, then running what boot runs."
simplifies: "grep keeps only the lines about this parameter; systemd-sysctl also reads the other files listed, which set other parameters. The run left 99-local.conf as it was, the state your Predict asks about."
scene:
  - {type: terminal, host: "root@srv1: ~", prompt: "#", from: "systemd-processes-proc-sysctl on srv1, systemd-sysctl on Debian 13 (run Dec 21)"}
  - type: table
tables:
  "in reading order":
    columns: [file, sets it to]
    rows: []
simulate:
  - caption: "Two folders of settings files: /usr/lib/sysctl.d holds the distribution's own, /etc/sysctl.d this server's. 99-local.conf is the one the previous administrator left."
    run:
      cmd: ls /etc/sysctl.d /usr/lib/sysctl.d
      out: |
        /etc/sysctl.d:
        10-coredump-debian.conf
        50-pid-max.conf
        99-local.conf
        README.sysctl

        /usr/lib/sysctl.d:
        10-coredump-debian.conf
        50-pid-max.conf
      hl: {"99-local.conf": info}
  - caption: "Add 90-no-ping.conf with the setting at 1, and leave 99-local.conf as it is."
    run:
      cmd: "echo 'net.ipv4.icmp_echo_ignore_all = 1' > /etc/sysctl.d/90-no-ping.conf"
      out: ""
  - caption: "--cat-config prints every file in the order systemd-sysctl reads them, each under a # /path line: 90 comes before 99, by name."
    run:
      cmd: "/usr/lib/systemd/systemd-sysctl --cat-config | grep -B2 icmp_echo"
      out: |
        # /etc/sysctl.d/90-no-ping.conf
        net.ipv4.icmp_echo_ignore_all = 1
        --
        # /etc/sysctl.d/99-local.conf
        # local overrides (left by the previous administrator)
        net.ipv4.icmp_echo_ignore_all = 0
      hl: {"90-no-ping.conf": info, "99-local.conf": warn}
    tables: {"in reading order": {set: [[90-no-ping.conf, "1 (read first)"], [99-local.conf, "0 (read last)"]]}}
  - caption: "Run what boot runs. systemd-sysctl writes 1, then 0, and the later write wins: the value is 0, and srv1 answers pings again. To keep 1, the old line in 99-local.conf has to go, which is what Task 3 does."
    run:
      cmd: systemctl restart systemd-sysctl; sysctl net.ipv4.icmp_echo_ignore_all
      out: "net.ipv4.icmp_echo_ignore_all = 0"
      hl: {"= 0": bad}
    mark: {"in reading order": {99-local.conf: bad}}
```

**Task 3.** Make "ignore pings" the boot-time setting. Write it in its own file, take the old setting out of `99-local.conf`, and run what boot runs:

| Line | What it does |
|---|---|
| `echo '…' > /etc/sysctl.d/90-no-ping.conf` | creates the new file with one line: the setting at 1 |
| `sed -i 's/^…= 0$/# …/' …/99-local.conf` | edits the file in place (`-i`): the line that sets the value to 0 becomes a comment, starting with `#`, which says where the setting now lives. `^` and `$` mean the whole line must match; `\.` is a literal dot |
| `/usr/lib/systemd/systemd-sysctl --cat-config` | runs the program the boot service runs, but only to print (`--cat-config`) every file it would read, in its order, each under a `# /path` line |
| `\| grep -B2 icmp_echo` | keeps the lines that mention `icmp_echo`, plus the 2 lines before (`-B2`) each, so you also see the file's `# /path` header (grep(1)) |
| `systemctl restart systemd-sysctl` | runs the boot-time service again now, so it reads the files and writes the values |
| `sysctl net.ipv4.icmp_echo_ignore_all` | reads the value it left |

```bash on:srv1
echo 'net.ipv4.icmp_echo_ignore_all = 1' > /etc/sysctl.d/90-no-ping.conf
sed -i 's/^net\.ipv4\.icmp_echo_ignore_all = 0$/# net.ipv4.icmp_echo_ignore_all = 0  (now set in 90-no-ping.conf)/' /etc/sysctl.d/99-local.conf
/usr/lib/systemd/systemd-sysctl --cat-config | grep -B2 icmp_echo
systemctl restart systemd-sysctl
sysctl net.ipv4.icmp_echo_ignore_all
```

### What happened

`--cat-config` showed every file `systemd-sysctl` reads, in its order, so you could see exactly which file sets the value last. With the old line commented out, the only setting left is yours.

`systemctl restart systemd-sysctl` did the work a boot does: it read the files and wrote 1, and `sysctl` agreed. Had you left `99-local.conf` alone, the restart would have set the value back to 0 and silently undone Task 2. That is exactly what would have happened at the next real boot.

Debian keeps its own defaults in `/usr/lib/sysctl.d`, such as `kernel.pid_max` and the core dump pattern. A file in `/etc/sysctl.d` with the same name replaces one there. That is how you override a distribution default without editing the distribution's file.

`srv1` does exactly that. Its `/etc/sysctl.d/10-coredump-debian.conf` and `50-pid-max.conf` keep only `net.` lines, because those two `kernel.` settings belong to the shared VM (Concepts).

```quiz
question: "/etc/sysctl.d has 10-tune.conf setting a parameter to 5 and 60-tune.conf setting it to 7. After boot, what is it?"
choices:
  - text: "7, because files are applied in name order and the last setting wins"
    correct: true
    why: "systemd-sysctl reads 10-tune.conf first and 60-tune.conf after it, so 7 is written last."
  - text: "5, because the first file to set a parameter keeps it"
    why: "Later files override earlier ones, which is why names start with numbers."
  - text: "Whichever was changed most recently"
    why: "File times play no part; only the names decide the order."
```

## Summary

- Nothing under /proc is stored on a disk. The kernel writes each answer from its own tables when a program reads the file.
- Each process has a folder named by its number, with its command line, starting environment, open files and limits.
- You found the exporter's port in its environment, long after the script that set it had gone.
- The environment file is a snapshot from the moment the program was loaded. Later changes don't show in it.
- The files under /proc/sys are the kernel's settings, and sysctl reads and writes them by a dotted name.
- You made the server ignore pings. The change took effect at once, and it would have been gone after a restart.
- You made the setting permanent with a file of its own. The files are read in order of their names, and the last one wins.
- Network settings belong to one network namespace. Most other settings belong to the shared kernel, so a container shouldn't change them.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Pseudo-file system | Files the kernel writes on the spot; nothing is stored on a disk | /proc is the kernel talking |
| Kernel parameter | An adjustable setting of the running kernel | /proc is the kernel talking |
| Environment snapshot | The variables a program had at the moment it was loaded | Inside /proc/PID |
| sysctl | The command that reads and writes kernel parameters by name | Kernel parameters and sysctl |
| systemd-sysctl | The service that applies the saved settings at every boot | Kernel parameters and sysctl |
| Network namespace | A container's own private copy of the network settings | Which settings belong to whom |
| Echo request and reply | The two messages of a ping | Part 2 |
| Last one wins | The rule when two files set the same parameter | Part 3 |

## Verify

```console
labctl check systemd-processes-proc-sysctl
```

The **Checks** panel runs the same checks.

## Security lens

- Secrets passed in environment variables, like `EXPORTER_TOKEN`, are readable by root and the process's owner in `/proc/PID/environ` for the process's whole life. A file only the service can read is safer.
- `ls -l /proc/*/exe` shows which file each process really runs, even if the file was replaced or deleted afterwards (the link then ends in `(deleted)`). That is a classic sign of malware that removes itself.
- Network hardening parameters are set the same way as this lab's: `net.ipv4.conf.all.accept_redirects = 0`, `net.ipv4.conf.all.rp_filter = 1`, `net.ipv4.tcp_syncookies = 1` in `/etc/sysctl.d`. `systemd-sysctl --cat-config` shows what boot will really apply.
- A file sorted later can quietly override yours, as `99-local.conf` did. Review the whole merged list, not just the file you wrote.

## Further consideration

1. `srv1` could change `net.` parameters without affecting other containers, but not `vm.swappiness`. If you ran several services as containers on one host, which kernel settings could each one tune for itself, and which would you have to agree on for the whole host?
2. Is stopping pings worth it? What does it cost the people who troubleshoot the network, and what would an attacker use instead to find `srv1`?

## Reference

- [proc(5)](https://man7.org/linux/man-pages/man5/proc.5.html): the pseudo-file system, `/proc/PID`, `/proc/loadavg`, `/proc/uptime`, `/proc/sys` (Concepts)
- [proc_pid_cmdline(5)](https://man7.org/linux/man-pages/man5/proc_pid_cmdline.5.html), [proc_pid_environ(5)](https://man7.org/linux/man-pages/man5/proc_pid_environ.5.html), [proc_pid_fd(5)](https://man7.org/linux/man-pages/man5/proc_pid_fd.5.html), [proc_pid_exe(5)](https://man7.org/linux/man-pages/man5/proc_pid_exe.5.html) and [proc_pid_limits(5)](https://man7.org/linux/man-pages/man5/proc_pid_limits.5.html): a process's command line, initial environment, open descriptors, program file, and limits with their soft and hard values (Part 1)
- [pgrep(1)](https://man7.org/linux/man-pages/man1/pgrep.1.html): finding a process by exact name, `-x` (Part 1)
- [sysctl(8)](https://man7.org/linux/man-pages/man8/sysctl.8.html): reading and writing parameters by dotted name, `-w`, `-a` (Concepts, Part 2)
- [ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html): `-c` count and `-W` reply timeout (Part 2)
- [grep(1)](https://man7.org/linux/man-pages/man1/grep.1.html): `-E` extended patterns, `-B` lines of context before a match (Parts 1 and 3)
- [sysctl.d(5)](https://www.freedesktop.org/software/systemd/man/latest/sysctl.d.html): the folders, file name order across folders, later settings override earlier ones, `/etc` files replacing `/usr/lib` ones of the same name (Part 3)
- [systemd-sysctl.service(8)](https://www.freedesktop.org/software/systemd/man/latest/systemd-sysctl.service.html): applying the files at boot, `--cat-config` (Part 3)
- [Linux kernel documentation, IP Sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `icmp_echo_ignore_all`, `accept_redirects`, `rp_filter`, `tcp_syncookies` (Part 2, Security lens)
- [network_namespaces(7)](https://man7.org/linux/man-pages/man7/network_namespaces.7.html): each namespace has its own `/proc/sys/net` (Concepts)
- [proc(4), Unix Eighth Edition manual](http://man.cat-v.org/unix_8th/4/proc): processes read and written with ordinary file calls, owner-only permission (Introduction)
- [USENIX, About](https://www.usenix.org/about): the association's full name (Introduction)
- Pike, Presotto, Dorward, Flandrena, Thompson, Trickey and Winterbottom, ["Plan 9 from Bell Labs"](https://9p.io/sys/doc/9.html): why a file interface; it also cites T.J. Killian, "Processes as Files", USENIX Summer 1984 (Introduction, Concepts)
- [Documentation for /proc/sys](https://docs.kernel.org/admin-guide/sysctl/index.html): sysctl configures the kernel at run-time (Concepts)
- [sysctl(2)](https://man7.org/linux/man-pages/man2/sysctl.2.html): the system call, from 4.4BSD, removed in Linux 5.5 (Introduction)
- [systemd.exec(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html): environment variables are not suitable for secrets (Part 1)
- [RFC 792](https://www.rfc-editor.org/rfc/rfc792.html), Introduction, and [RFC 1122 §3.2.2.6](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.2.2.6): why the control messages exist, and the duty to answer echo requests (Part 2)
