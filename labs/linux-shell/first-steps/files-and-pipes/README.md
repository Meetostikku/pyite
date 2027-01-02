# Reading files and output: cat, grep, pipes and redirection

## Introduction

**What it is, and the problem.** On Linux, almost everything you need to know about a machine is written down as plain text: its settings, its logs, even the kernel's live tables. The hard part is finding the one line that matters among thousands, and keeping the answer. This lab's tools do that: `cat` and `less` show a file, `grep` picks out the lines you want, a pipe hands one command's output to the next, and redirection saves output in a file.

**Where it came from.** `shell-first-steps-commands` and the module's primer, `shell-primer`, tell how Unix and its shell began at Bell Laboratories. Plain text was part of that system's outlook. In 1978 the foreword to a Bell System Technical Journal issue on Unix, by McIlroy, Pinson and Tague, listed maxims that had gained currency among the system's builders and users, including: expect the output of every program to become the input to another, as yet unknown, program, and avoid stringently columnar or binary input formats ([McIlroy, Pinson and Tague, 1978](https://archive.org/details/bstj57-6-1899)).

**Where this lab fits.** This is lab 2 of three in the series `shell-first-steps`. It builds on the commands, paths and `>` of `shell-first-steps-commands`, and `shell-first-steps-users-processes` comes next, where you stop the background job whose log you watch here. Later, `shell-text-streams` looks underneath pipes and redirection, and `shell-text-regex` makes `grep` precise.

## Before you start

- `shell-first-steps-commands`: commands and options, paths, `cd` and `ls`, echo with >, stopping a program with Ctrl+C, and the `/root/answers` folder.

This is lab 2 of a series of three. "Lab 1" below is the lab above, and "lab 3" is the one on users, permissions and processes, shell-first-steps-users-processes.

## Scenario

On Linux almost everything you need to know is written down as plain text: settings in `/etc`, logs in `/var/log`, and even the kernel's live tables under `/proc`. In this lab you read those files on `h1`, search them, chain small commands together, and save a command's output into a file. Since the lab started, a background job on `h1` has been pinging `h2` every five seconds and logging each reply; you will watch that log grow.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `h1` | Linux host (Alpine) | your machine | `eth1` `192.168.1.10/24`, gateway `192.168.1.1` |
| `r1` | FRRouting (FRR) router | joins the networks | `eth1` `192.168.1.1/24`, `eth2` `192.168.2.1/24` |
| `h2` | Linux host (Alpine) | a small server | `eth1` `192.168.2.10/24`, gateway `192.168.2.1` |

### What's real here

The nodes are containers on the PYITE virtual machine, as lab 1 explained, and every file you read in this lab is real. Three things are PYITE's own, and the lab says so where you meet them:

- `/etc/resolv.conf` was written by the container software and then trimmed by PYITE, so it names no Domain Name System (DNS) server (Part 1).
- The pinger is a small background job PYITE started on `h1` when the lab began, so that there is a log to watch (Part 1).
- `eth0` and its network are PYITE's hidden management network, not part of the lab (Part 3).

The tables under `/proc` come from the kernel of the PYITE virtual machine, which all the nodes share. Each node still sees only its own interfaces and routes there, as the outputs in Part 3 show: `h1`'s files give `h1`'s view, as on a real host.

## Concepts for this lab

### Everything is a text file

Many network devices keep their state behind commands of their own. Linux mostly writes it into plain text files that any program can read. So a handful of reading commands can find out a lot. Three kinds of file matter here:

| Kind | Where | Example | Changes |
|---|---|---|---|
| settings | `/etc` | `/etc/hosts` (names to addresses), `/etc/resolv.conf` (which DNS server to ask), `/etc/protocols`, `/etc/services` | only when someone edits them |
| logs | `/var/log` | `/var/log/pinger.log` | grow as programs run |
| kernel tables | `/proc` | `/proc/net/route`, `/proc/net/arp` | every moment; nothing is stored on disk |

Treating things as files is a deliberate Unix habit, and its authors said what it buys. Their paper (1974, revised 1978) made each device a special file in /dev and listed three gains: file and device input and output work alike, a program that expects a file name can be handed a device name, and devices get the same permission checks as files ([Ritchie and Thompson, 1978](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/cacm.html)). /proc carries the idea further: in Linux it is a pseudo-filesystem, an interface to the kernel's own data structures that looks like files ([proc(5)](https://man7.org/linux/man-pages/man5/proc.5.html)).

Plain text is the other half. The builders of Unix had a maxim for it: expect the output of every program to become the input to another, as yet unknown, program ([McIlroy, Pinson and Tague, 1978](https://archive.org/details/bstj57-6-1899)). The price is that every reader must parse text, and Part 3 meets a table whose text form is far from friendly.

### Standard input, standard output, standard error

Picture each program as a machine with one way in and two ways out. Every program starts with these three channels already open:

| Channel | Short name | Used for | Normally connected to |
|---|---|---|---|
| **standard input** | stdin | what the program reads | your keyboard |
| **standard output** | stdout | its results | your screen |
| **standard error** | stderr | its complaints and error messages | your screen too |

The shell can reconnect any of them, to a file or to another program, before the program starts. The program never knows; it just reads and writes as usual.

That split of work is the point. Ritchie and Thompson's paper explains that the file name after > or < is read by the shell and never passed to the command, so no command needs any code of its own for redirection; it only uses descriptors 0 and 1, the numbers of its standard input and standard output ([Ritchie and Thompson, 1978](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/cacm.html)).

Standard error is separate for a reason: with output sent to a file, error messages stay on the terminal and don't silently end up in that file ([Ritchie and Thompson, 1978](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/cacm.html)). Part 3 shows that behavior.

```mermaid
flowchart LR
  K["keyboard"] -- stdin --> P["a program<br/>(grep, ip, ...)"]
  P -- stdout --> S["screen"]
  P -- stderr --> S
```

That one idea gives you the tools of this lab. The `|` is the vertical bar key, usually above Enter:

| You write | Means | Example |
|---|---|---|
| `cmd > file` | stdout goes into `file`, replacing what was there | `ip route > routes.txt` |
| `cmd >> file` | stdout is added to the end of `file` | `date >> notes.txt` |
| `cmd 2> file` | stderr goes into `file` | `ls /nosuch 2> errors.txt` |
| `cmd1 \| cmd2` | a **pipe**: stdout of `cmd1` becomes stdin of `cmd2` | `grep udp /etc/services \| wc -l` |

A pipe is why Linux tools are small. `grep` only finds lines, `wc` only counts, `sort` only sorts; chained, they answer questions none of them could alone.

Without pipes there were clumsy options, and the Unix paper names two. Without a pipe, you could run each step into a temporary file, feed that file to the next step, and delete the files afterwards. Without any redirection, every program would have to grow options for everything a user might want done to its output, which the authors called surprising and, for efficiency reasons, unwise ([Ritchie and Thompson, 1978](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/cacm.html)). A program that reads its standard input, changes it and writes its standard output is called a **filter**.

The limit Ritchie admits is that a pipeline is a straight line: one program's output feeds exactly one next program ([Ritchie, 1979](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html)).

### The reading tools

Each reading tool answers one question about a file, so you pick the tool by the question: how long is it, where is the part I need, is it still growing? The table pairs each with its question.

| Command | Shows | Use it when |
|---|---|---|
| `cat FILE` | the whole file at once | the file is short |
| `less FILE` | one screen at a time; Space down, `b` up, `/word` search, `q` quit | the file is long |
| `head FILE`, `head -n 3 FILE` | the first 10 (or 3) lines | you want the top, often the column titles |
| `tail FILE`, `tail -f FILE` | the last 10 lines; with `-f`, keeps showing new lines as they are written, until Ctrl+C | you are watching a log |
| `grep WORD FILE` | only the lines containing `WORD` | you are looking for one thing |
| `wc -l` | counts lines | "how many?" |
| `sort`, `uniq -c` | sorts lines; counts runs of identical lines | "how many of each?" |

grep is the reading tool this lab leans on hardest. It is named after an editor command, g/re/p (Going deeper, at the end of Part 1). Its options decide which lines count as a match, and the wrong choice makes a count come out wrong (Part 2 shows one).

`grep` has options you will use all the time:

| Option | Does |
|---|---|
| `-i` | ignores the difference between upper and lower case |
| `-w` | matches whole words only: `tcp` but not a longer word that contains it |
| `-v` | shows the lines that do **not** match |
| `-c` | prints only a count of the matching lines |
| `-n` | puts each line's number in front of it |

## Part 1 — Looking inside files

### The idea

When a name will not resolve or a service will not start, the cause is very often one line in one text file. Reading files quickly, and finding the right line, is one of the most used Linux skills in this course: dozens of later labs ask you to `cat`, `grep`, `head` or `tail` something.

```mermaid
flowchart LR
  F["a file"] --> C{"how long?"}
  C -- short --> CAT["cat"]
  C -- long --> L["less, head"]
  C -- growing --> T["tail -f"]
  F --> G["grep WORD:<br/>just the lines you need"]
```

### See it

DNS is the system that turns a name such as `example.com` into an address. `/etc/resolv.conf` tells `h1` which DNS server to ask. `cat` (short for concatenate) prints a whole file to the screen; its argument is the file:

```bash on:h1
cat /etc/resolv.conf
```

```text
# Generated by Docker Engine.
# This file can be edited; Docker Engine will not make further changes once it
# has been modified.

search .
options edns0 trust-ad ndots:0

# Based on host file: '/etc/resolv.conf' (internal resolver)
# ExtServers: [192.168.5.2]
# Overrides: [nameservers]
# Option ndots from: internal
```

Read it line by line:

- Lines that start with `#` are **comments**: notes for people, ignored by programs. Most of this file is comments.
- `search` and `options` tune how names are looked up (resolv.conf(5)); you won't need them here.
- A `nameserver` line would name the DNS server to ask, and here there is none.

That missing line is PYITE's doing. The container software, Docker (named in the first comment), would answer names itself, at the address `127.0.0.11`, and would write a `nameserver` line for it. PYITE removes that line. So a name on `h1` resolves only from the lab's own `/etc/hosts` (the next lab looks at it), and never leads to a node in another lab. The DNS labs (`basics-dns`) add servers you can watch.

Every packet starts with an Internet Protocol (IP) header, and one field in it, Protocol, is a number that says what is inside. `/etc/protocols` lists those numbers with their names. It is long, so look at the top first. `head` prints the first lines of a file, and `-5` asks for five (it is a short form of `-n 5`):

```bash on:h1
head -5 /etc/protocols
```

```text
# Internet (IP) protocols
#
# Updated from http://www.iana.org/assignments/protocol-numbers and other
# sources.
# New protocols will be added on request if they have been officially
```

These first five lines are all comments. Each real line below them holds four fields: a name, a number, an alias and a comment. Rather than read all 68 lines, ask `grep` for one. `grep` prints only the lines that contain the word you give it; `-w` makes it match `tcp` only as a whole word:

```bash on:h1
grep -w tcp /etc/protocols
```

```text
tcp	6	TCP		# transmission control protocol
```

Read the fields left to right: the name `tcp`, the number `6`, the alias `TCP`, and after `#` a comment that spells it out. So every Transmission Control Protocol (TCP) packet you will capture in this course carries `6` in its IP Protocol field. Tools such as `tcpdump`, which captures packets, look the name up in this file.

```show
title: "The number tcpdump turns into a name"
text: "Simulated: two packets leave h1 for h2. Each IP header carries a protocol number; /etc/protocols is where tools look up its name."
simplifies: "Only the Protocol field and the addresses are shown; a real IP header has a dozen more fields."
simulate:
  - caption: "A web request: the IP header's Protocol field is 6, which /etc/protocols names tcp."
    send:
      - path: [h1, r1, h2]
        label: "Protocol 6 (tcp)"
        color: "#e8590c"
        pdu: {proto: IPv4 + TCP, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, Protocol: 6 (tcp), Dest port: "80"}
        tag: [Protocol]
  - caption: "A ping: Protocol 1, icmp (the Internet Control Message Protocol). The number is all that's on the wire; the name comes from the file."
    send:
      - path: [h1, r1, h2]
        label: "Protocol 1 (icmp)"
        color: "#e8590c"
        pdu: {proto: IPv4 + ICMP, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, Protocol: 1 (icmp)}
        tag: [Protocol]
  - caption: "So a tool that shows a protocol's name looked up the number in /etc/protocols. Routing protocols such as OSPF also run directly inside IP, with numbers of their own in the same file: Task 1 finds one."
```

**Predict.** Open Shortest Path First (OSPF) is a routing protocol that runs directly inside IP, with no TCP or User Datagram Protocol (UDP) in between. Will `grep -w ospf /etc/protocols` find a line? Which of the line's four fields will hold the answer?

**Task 1.** Find OSPF's protocol number in `/etc/protocols` and write only the number into `/root/answers/ospf-proto`. The first line searches; in the second, replace `YOUR-ANSWER` with the number before you press Enter (`echo` and `>` as in lab 1):

```bash on:h1
grep -w ospf /etc/protocols
echo YOUR-ANSWER > /root/answers/ospf-proto
```

### Watching a log grow

Logs are files that programs keep adding to. The background job on `h1` is a `ping` that sends one Internet Control Message Protocol (ICMP) echo request to `h2` every five seconds. It writes one line per reply into `/var/log/pinger.log`. Show its first three lines (`-3` is short for `-n 3`):

```bash on:h1
head -3 /var/log/pinger.log
```

```text
PING 192.168.2.10 (192.168.2.10) 56(84) bytes of data.
[1796614805.222471] 64 bytes from 192.168.2.10: icmp_seq=1 ttl=63 time=0.053 ms
[1796614810.411936] 64 bytes from 192.168.2.10: icmp_seq=2 ttl=63 time=0.160 ms
```

The first line is `ping`'s header: it pings `192.168.2.10` with 56 bytes of test data in each request, which makes 84 bytes once the ICMP and IP headers are added (ping(8)). Then each reply has one line:

| Field | Means |
|---|---|
| `[1796614805.222471]` | when the reply arrived, in seconds since 1 January 1970, the way Linux keeps time inside. The job asks `ping` for this with its `-D` option. |
| `64 bytes from 192.168.2.10` | the reply's size, 56 bytes of data plus an 8-byte ICMP header, and who sent it |
| `icmp_seq=1` | counts the pings: 1, 2, 3… |
| `ttl=63` | the Time to Live (TTL) left when the reply arrived: one router passed (lab `basics-ping-traceroute`) |
| `time=0.053 ms` | the round trip, in milliseconds |

The two times in brackets are about five seconds apart, the job's interval. Yours will be other numbers.

```show
title: "The pinger writes, tail -f reads"
text: "Live mode animates the background pinger's real echo requests on h1–r1, one every 5 seconds. Each reply becomes one new line in /var/log/pinger.log."
simplifies: "Simulate shortens the five seconds between pings to one step; writing the log line happens inside h1 and is told in the caption."
live: {link: "h1:eth1", filter: "icmp", match: "request|reply", label: "pinger", color: "#e8590c"}
simulate:
  - caption: "The background pinger on h1 sends an echo request to h2, 192.168.2.10. It leaves eth1 for the gateway r1, which forwards it out of eth2 to h2."
    send:
      - path: [h1, r1, h2]
        label: "echo request · seq 1"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, Seq: 1, TTL: 64}
        tag: [Seq, Destination IP]
  - caption: "h2's echo reply comes back with TTL 63, one less than h2 set, because r1 passed it on. The pinger writes one line for it into /var/log/pinger.log, and tail -f prints that line as soon as it lands."
    send:
      - path: [h2, r1, h1]
        label: "reply → log line"
        color: "#c2255c"
        pdu: {proto: ICMP Echo Reply, Source IP: 192.168.2.10, Destination IP: 192.168.1.10, Seq: 1, TTL on arrival: 63}
        tag: [Seq, TTL on arrival]
  - caption: "Five seconds later seq 2 makes the same round trip and becomes the next line in the log. tail -f keeps waiting for more until you press Ctrl+C; the pinger keeps going either way."
    send:
      - path: [h1, r1, h2]
        label: "echo request · seq 2"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, Seq: 2, TTL: 64}
        new: [Seq]
        tag: [Seq]
      - path: [h2, r1, h1]
        label: "reply → log line"
        color: "#c2255c"
        at: 1.6
        pdu: {proto: ICMP Echo Reply, Source IP: 192.168.2.10, Destination IP: 192.168.1.10, Seq: 2, TTL on arrival: 63}
        new: [Seq]
        tag: [Seq]
```

Now follow it live. `tail` prints the last lines of a file, and `-f` (follow) keeps it open and prints each new line as it is added:

```bash on:h1
tail -f /var/log/pinger.log
```

A new line appears every five seconds. Press **Ctrl+C** to stop watching; the job itself keeps running. Lab 3 finds it and stops it.

```show
title: "tail -f on the pinger's log, line by line"
text: "Step through tail -f following /var/log/pinger.log on a freshly started h1, as it printed."
simplifies: "This run started right after the lab did, so the log held only the header and one reply; timeout stopped tail after 17 seconds, where you press Ctrl+C."
scene: {type: terminal, host: "root@h1: /", prompt: "#", from: "shell-first-steps-files-and-pipes on h1, BusyBox tail and iputils ping (run Dec 21)"}
simulate:
  - caption: "tail -n 2 prints the last two lines first: ping's header and the first reply. Then -f (follow) keeps the file open and waits."
    run:
      cmd: tail -n 2 -f /var/log/pinger.log
      out: |
        PING 192.168.2.10 (192.168.2.10) 56(84) bytes of data.
        [1797849028.640022] 64 bytes from 192.168.2.10: icmp_seq=1 ttl=63 time=2027 ms
      hl: {"icmp_seq=1": info}
  - caption: "About three seconds later the pinger writes the next reply into the log, and tail prints it as soon as it lands."
    run:
      cmd: ""
      out: "[1797849031.616721] 64 bytes from 192.168.2.10: icmp_seq=2 ttl=63 time=0.372 ms"
      hl: {"icmp_seq=2": ok}
  - caption: "Then one line every five seconds: the time in brackets goes up by about 5 each time. tail adds nothing of its own; it only shows what the pinger wrote."
    run:
      cmd: ""
      out: |
        [1797849036.650170] 64 bytes from 192.168.2.10: icmp_seq=3 ttl=63 time=0.423 ms
        [1797849041.760256] 64 bytes from 192.168.2.10: icmp_seq=4 ttl=63 time=0.148 ms
      hl: {"1797849036": info, "1797849041": info}
  - caption: "tail is stopped (here by timeout, by Ctrl+C for you). The pinger is a separate program and keeps writing; the next tail -f will show the newer lines."
    run:
      cmd: ""
      out: |
        [1797849046.890012] 64 bytes from 192.168.2.10: icmp_seq=5 ttl=63 time=0.302 ms
        Terminated
      hl: {"Terminated": muted}
```

### What happened

`cat`, `head` and `grep` each opened the file, read it, and wrote lines to stdout, your screen. `tail -f` is different: after the last line it waits, checks the file again, and prints whatever was added. That is how engineers watch a router's log while they change something: one terminal follows the log, another makes the change.

Following has a subtlety that bites on real servers. On full Linux systems, tail -f from GNU (GNU's Not Unix) coreutils follows the open file, not its name, so if the log is renamed it keeps tracking the end of the renamed file. That is the wrong behavior when logs are rotated, renamed and replaced by a fresh file under the old name: tail then waits on the old file and shows nothing new. Its manual points to its follow-by-name mode instead, which capital F turns on ([tail(1)](https://man7.org/linux/man-pages/man1/tail.1.html)). If tail -f goes quiet on a busy server, check whether the log was rotated before you blame the program writing it.

```quiz
question: "/etc/services is hundreds of lines long. What's the quickest way to see only the line for port 53?"
choices:
  - text: "grep -w 53 /etc/services"
    correct: true
    why: "grep prints only matching lines; -w matches 53 as a whole word, not inside 5353."
  - text: "cat /etc/services and scroll"
    why: "That works, but on a long file you'll miss it; grep finds it for you."
  - text: "tail -f /etc/services"
    why: "tail -f follows a growing file; /etc/services doesn't grow, and it shows only the end."
```

```quiz
question: "tail -f /var/log/pinger.log keeps printing new lines. What happens when you press Ctrl+C?"
choices:
  - text: "tail stops watching; the pinger keeps running and the log keeps growing"
    correct: true
    why: "tail only reads the file. Lab 3 finds the pinger process and stops it."
  - text: "The pinger stops too"
    why: "The pinger is a separate process; Ctrl+C reaches only the program in your terminal."
  - text: "The log file is closed and can't grow any more"
    why: "Readers don't affect the writer; it keeps adding a line every five seconds."
```

<details class="deeper"><summary>Going deeper: where grep came from</summary>

**grep.** McIlroy recalls that grep appeared when Thompson "was asked how to search for patterns in a file that was too big for the editor". Thompson "promptly liberated his regular expression recognizer" from the ed editor and named the new program after ed's command g/re/p: globally, for a regular expression, print. It appeared in the Fourth Edition, "was an instant hit and soon entered our language as a verb" ([McIlroy, A Research UNIX Reader](https://mcilroy.cs.dartmouth.edu/reader.pdf)).

Wikipedia adds that Thompson first wrote it to help Lee McMahon study the text of The Federalist Papers, and that ed could not search that much text because it loaded the whole file into memory ([Wikipedia, grep](https://en.wikipedia.org/wiki/Grep)); the article cites a Brian Kernighan interview and his book The Unix Programming Environment for these.

</details>

## Part 2 — Pipes: small tools, chained

### The idea

`/etc/services` is the companion of `/etc/protocols`: it lists well-known services by port number. Suppose you need to know how many UDP services it lists. No command does exactly that. But `grep` can pick the UDP lines, and `wc -l` (word count, counting lines) can count lines. A pipe joins them, so the answer is one line of typing.

```mermaid
flowchart LR
  F["/etc/services<br/>361 lines"] --> G["grep /udp<br/>keeps UDP lines"]
  G -- "pipe |" --> W["wc -l<br/>counts them"]
  W --> N["a number<br/>on screen"]
```

### See it

Each line in `/etc/services` names a service, then its port number and its transport protocol, written `port/protocol`. Look up port 53, again with `-w` so that a longer number such as 5353 doesn't match:

```bash on:h1
grep -w 53 /etc/services
```

```text
domain		53/tcp				# Domain Name Server
domain		53/udp
```

Both lines name the service `domain`, which is DNS, on port 53. It is listed twice, `53/tcp` and `53/udp`, because DNS uses both. The comment on the first line says what the service is.

A longer chain answers "how many services of each protocol?". Read it left to right; each `|` hands one command's output to the next:

| Stage | Does |
|---|---|
| `grep -v "^#" /etc/services` | drops the comment lines. `^` means "start of the line", so `^#` is a line that starts with `#`; `-v` keeps the lines that don't match. |
| `grep -o "/[a-z]*"` | keeps only the matching part of each line (`-o`): a `/` followed by small letters, such as `/tcp` or `/udp` |
| `sort` | puts the lines in order, so identical ones sit together |
| `uniq -c` | turns each run of identical lines into one line with a count in front |

The quotes matter: without them the shell would treat `/[a-z]*` as a pattern for file names and replace it before `grep` started (the primer's "How bash reads a line"). Quoted, `grep` gets it as typed.

```bash on:h1
grep -v "^#" /etc/services | grep -o "/[a-z]*" | sort | uniq -c
```

```text
      7 /
      4 /ddp
      1 /sctp
      1 /server
    218 /tcp
     95 /udp
      1 /wbc
```

Each line is a count, then the piece it counted. Most services are TCP: 218, against 95 for UDP. The odd ones (`/`, `/server`, `/wbc`) are places where the pattern caught part of a comment. Real data is messy, and checking the output of each step is part of the job.

```show
title: "A pipe chain, stage by stage"
text: "Simulated: grep -v \"^#\" /etc/services | grep -o \"/[a-z]*\" | sort | uniq -c on h1. Each arrow carries lines of text; between two programs it is a pipe, one program's stdout feeding the next one's stdin."
simplifies: "All of this happens inside h1. The lines really flow a few at a time, all programs running at once; here each stage is shown as one step."
stage:
  nodes:
    file: {at: [60, 60], icon: "📄", label: /etc/services}
    g1: {at: [300, 60], icon: "⚙", label: "grep -v \"^#\""}
    g2: {at: [540, 60], icon: "⚙", label: "grep -o"}
    sort: {at: [540, 230], icon: "⚙", label: sort}
    uniq: {at: [300, 230], icon: "⚙", label: "uniq -c"}
    screen: {at: [60, 230], icon: "🖥", label: your screen}
  links: [file-g1, g1-g2, g2-sort, sort-uniq, uniq-screen]
tables:
  "h1: lines flowing through the pipe":
    columns: [stage, process, lines out]
    rows: []
simulate:
  - caption: The shell starts all four programs at once and connects them with three pipes, before any of them reads a byte.
  - caption: grep -v "^#" reads all 361 lines of /etc/services and passes on the 324 that aren't comments.
    send: [{path: [file, g1, g2], label: "324 lines", color: "#e8590c"}]
    tables: {"h1: lines flowing through the pipe": {set: [["1", "grep -v", "324"]]}}
  - caption: grep -o keeps only the matching part, such as /tcp, one piece per line. Some lines match twice, so 327 pieces come out.
    send: [{from: g2, to: sort, label: "327 pieces", color: "#e8590c"}]
    tables: {"h1: lines flowing through the pipe": {set: [["2", "grep -o", "327"]]}}
  - caption: sort must read every piece before it can write the first, so it waits for the end, then passes all 327 on with identical ones together.
    send: [{from: sort, to: uniq, label: "327, sorted", color: "#e8590c"}]
    tables: {"h1: lines flowing through the pipe": {set: [["3", "sort", "327"]]}}
  - caption: "uniq -c turns each run of identical lines into one line with a count. Only those 7 lines reach the screen: 218 /tcp, 95 /udp and 14 other pieces, 327 in all."
    send: [{from: uniq, to: screen, label: "7 lines", color: "#c2255c"}]
    tables: {"h1: lines flowing through the pipe": {set: [["4", "uniq -c", "7"]]}}
```

**Predict.** `grep /udp /etc/services | wc -l` and `grep -c /udp /etc/services` both count lines. Will they print the same number? Why might someone still prefer the pipe?

**Task 2.** Count the lines in `/etc/services` that contain `/udp`, and write the number into `/root/answers/udp-count`. The first line below prints the count so you can read it. The second runs the same pipe and sends the end of it into the file with `>`. The third shows the file:

```bash on:h1
grep /udp /etc/services | wc -l
grep /udp /etc/services | wc -l > /root/answers/udp-count
cat /root/answers/udp-count
```

### What happened

The shell started `grep` and `wc` at the same time and connected them. Every line `grep` wrote went straight into `wc` instead of to the screen, so nothing was printed until `wc` had counted the last line. In the second command, `>` sent `wc`'s output into the file. The `/` in `/udp` matters: without it, `grep udp` would also count lines whose comments mention UDP.

As for the Predict: yes, both forms print the same number, because `grep -c` counts the matching lines just as `wc -l` counts the lines `grep` passes on. The pipe has one advantage: drop the `| wc -l` and you see the very lines being counted, which is how you check that the count means what you think.

One consequence of running each stage as its own program catches people out. In bash, each command of a pipeline runs in its own process, and the pipeline's exit status (the number a command ends with, 0 for success; lab 1's bash fold) is that of the last command only, unless the pipefail option is set ([Bash Reference Manual §3.2.3](https://tiswww.case.edu/php/chet/bash/bashref.html)). So if grep fails because you mistyped the file name, wc still counts zero lines and the pipeline reports success. The error message on the screen, sent by grep to standard error, is your only clue, which is one more reason to read what a chain prints.

<details class="deeper"><summary>Going deeper: what a pipe is inside the kernel</summary>

A pipe is a small buffer in the kernel with a writing end and a reading end. On Linux it holds 64
kibibytes by default. The shell creates one pipe per `|`, starts every program in the chain, and
connects each program's stdout to the writing end of one pipe and the next program's stdin to the
reading end.

Three behaviors follow from that, and you will meet all of them:

- **Back-pressure.** If the reader is slower than the writer, the buffer fills and the kernel
  pauses the writer until there is room. Nothing is lost and nothing piles up in memory.
- **Early exit.** `grep tcp /etc/services | head -3` stops as soon as `head` has its three lines:
  `head` exits, and the next time `grep` writes, the kernel sends it the `SIGPIPE` signal, which
  ends it quietly. (A signal is a small message from the kernel; lab 3 explains them.) A long chain on a huge file can finish in an instant this way.
- **End of input.** A reader sees "end of file" only when every writer has closed its end. That's
  why `sort` can wait for the last line: it knows input is over when `grep` exits.

Many programs also **buffer** their own output: when stdout is a pipe or a file rather than a
terminal, they collect several kilobytes before writing. That is why, on Debian, Ubuntu or Red Hat,
`tail -f log | grep reply | cut -c1-60` can seem to show nothing for a while; their `grep` has a
`--line-buffered` option that flushes each line at once. BusyBox `grep` on `h1` writes each matching line
straight away and has no `--line-buffered` option.

The 64 kibibytes is a Linux choice that has changed: before Linux 2.6.11 a pipe held one page,
4096 bytes on common hardware, and since then it holds 16 pages. A second number matters when
several programs write into one pipe: the Portable Operating System Interface (POSIX) standard says a write smaller than PIPE_BUF bytes must arrive
in one piece, not interleaved with other writers' data, and on Linux PIPE_BUF is 4096 bytes
([pipe(7)](https://man7.org/linux/man-pages/man7/pipe.7.html)). Larger writes may be mixed.

The two-ended design was the second try. McIlroy records that the first pipes, in the Third
Edition, used one file descriptor for both reading and writing, and the modern scheme with two came
in the next edition ([McIlroy, A Research UNIX Reader](https://mcilroy.cs.dartmouth.edu/reader.pdf)).

</details>

```quiz
question: "In grep /udp /etc/services | wc -l, what does wc -l read?"
choices:
  - text: "The lines grep writes, through the pipe, instead of the screen"
    correct: true
    why: "The pipe connects grep's stdout to wc's stdin. Nothing appears until wc prints its count."
  - text: "/etc/services itself"
    why: "wc was given no file name, so it reads its stdin: grep's output."
  - text: "grep's error messages"
    why: "A pipe carries stdout only; errors still go to the screen."
```

```quiz
question: "In the chain ... | sort | uniq -c, why must sort come before uniq -c?"
choices:
  - text: "uniq only merges identical lines that are next to each other, and sort puts them together"
    correct: true
    why: "Without sort, /tcp lines separated by /udp lines would be counted as separate runs."
  - text: "sort removes the comment lines"
    why: "grep -v \"^#\" does that, earlier in the chain."
  - text: "uniq can't read from a pipe"
    why: "It reads its stdin, which is the pipe from sort."
```

<details class="deeper"><summary>Going deeper: where pipes and the small reading tools came from</summary>

**Pipes.** Where pipes came from, from McIlroy's idea to the vertical bar, is told in `shell-primer`, Going deeper: where redirection and pipes came from.

**The reading tools.** The reading tools are old and small on purpose: wc dates from the First Edition, by J. F. Ossanna, and Thompson changed sort to read its standard input in the Fourth Edition, during what McIlroy calls the pipeline revolution ([McIlroy, A Research UNIX Reader](https://mcilroy.cs.dartmouth.edu/reader.pdf)).

</details>

## Part 3 — Saving output, and reading the kernel's own tables

### The idea

When you troubleshoot, you want "before" and "after" evidence: the routing table before a change, and after it. Redirection lets you keep any command's output in a file to compare later or attach to a ticket.

`ip route` shows `h1`'s routing table: the list `h1` checks to decide where to send each packet. `basics-linux-network-commands` reads it in detail; here you only need the gist:

```bash on:h1
ip route
```

```text
default via 192.168.1.1 dev eth1 
172.20.20.0/24 dev eth0 proto kernel scope link src 172.20.20.8 
192.168.1.0/24 dev eth1 proto kernel scope link src 192.168.1.10 
```

| Line | Means |
|---|---|
| `default via 192.168.1.1 dev eth1` | anything not listed below goes to the gateway `r1`, `192.168.1.1`, out of `eth1` |
| `172.20.20.0/24 dev eth0 …` | PYITE's management network (below) |
| `192.168.1.0/24 dev eth1 proto kernel scope link src 192.168.1.10` | `h1`'s own network is reached directly on `eth1`. The kernel added this route itself (`proto kernel`) when `h1` got its address; `scope link` means the addresses are right on that link, and `src` is the address `h1` sends from (ip-route(8)). |

`eth0` and `172.20.20.0/24` are PYITE's **management network**, which PYITE uses to reach each node and which never appears in the topology. Ignore it in every lab; the lab's own links are `eth1` and up.

```mermaid
flowchart LR
  I["ip route"] -- "stdout, with >" --> F["routes.txt"]
  I -- "stderr, still" --> S["screen"]
```

```show
title: "Where each output goes"
text: "Step through where the shell connects normal output (stdout) and error messages (stderr) for each command in this Part. It does this before the program starts; the program never knows."
simplifies: "Only the two output streams; input (stdin, stream 0) is left out. The date row is the Concepts table's example."
scene: {type: table, from: "shell-first-steps-files-and-pipes, the redirections in Part 3 on h1"}
tables:
  "h1: where output goes":
    columns: [command, output (stdout), errors (stderr)]
    rows:
      - ["ip route", screen, screen]
simulate:
  - caption: With no redirection, both output and errors go to your terminal. ip route prints its three routes on the screen.
  - caption: "ip route > /root/answers/routes.txt: the shell opens the file, empties it, and connects the output (stdout) to it. Errors would still reach the screen."
    tables: {"h1: where output goes": {set: [["ip route", routes.txt, screen]]}}
    mark: {"h1: where output goes": {"ip route": {output (stdout): ok}}}
  - caption: "ls /nosuch > /tmp/out.txt: the output goes to the file, but the error goes to the error stream (stderr), so ls: /nosuch: No such file or directory still reaches the screen."
    tables: {"h1: where output goes": {set: [["ls /nosuch > out.txt", out.txt, screen]]}}
    mark: {"h1: where output goes": {"ls /nosuch > out.txt": {errors (stderr): warn}}}
  - caption: "ls /nosuch 2> /tmp/err.txt: now the error stream goes into the file, and the screen stays quiet. cat /tmp/err.txt shows the saved error."
    tables: {"h1: where output goes": {set: [["ls /nosuch 2> err.txt", screen, err.txt]]}}
    mark: {"h1: where output goes": {"ls /nosuch 2> err.txt": {errors (stderr): ok}}}
  - caption: "date >> notes.txt: >> keeps what is in the file and adds to the end instead of emptying it first."
    tables: {"h1: where output goes": {set: [["date >> notes.txt", "notes.txt (end)", screen]]}}
    mark: {"h1: where output goes": {"date >> notes.txt": {output (stdout): info}}}
```

**Predict.** After `ip route > /root/answers/routes.txt`, what will appear on the screen? And what happens to the file's old contents if you run it twice?

**Task 3.** Save `h1`'s routing table into `/root/answers/routes.txt`, then show the file:

```bash on:h1
ip route > /root/answers/routes.txt
cat /root/answers/routes.txt
```

Errors do not follow `>`, because they go to stderr. Try it with a file that does not exist:

```bash on:h1
ls /nosuch > /tmp/out.txt
ls /nosuch 2> /tmp/err.txt
cat /tmp/err.txt
```

```text
ls: /nosuch: No such file or directory

ls: /nosuch: No such file or directory
```

The first error still reached the screen even though stdout went into a file. The second command printed nothing: its error went into `/tmp/err.txt`. The blank line above stands for it; in your terminal you'll see only its prompt. Then `cat` showed the error saved in the file.

<details class="deeper"><summary>Going deeper: the redirections engineers use every day</summary>

Each stream has a number, its **file descriptor**: 0 for stdin, 1 for stdout, 2 for stderr. `>` is
short for `1>`, which is why `2>` means "stderr". Three more forms come up constantly:

| You write | Means | Typical use |
|---|---|---|
| `cmd > file 2>&1` | stdout into `file`, then stderr to wherever stdout now goes | keep a command's complete output, errors included |
| `cmd 2> /dev/null` | throw stderr away | hide "permission denied" noise from a search |
| `cmd \| tee file` | `tee` copies its stdin both to the screen and to `file` | watch a capture or a log and save it at the same time |

The order in the first line matters. The shell applies redirections left to right, so
`cmd 2>&1 > file` sends stderr to the *screen* (where stdout pointed at that moment) and only stdout
to the file. `/dev/null` is a special file that accepts anything written to it and discards it.
The Bash manual uses the same pair as its own example of why the order of redirections matters
([Bash Reference Manual §3.6](https://tiswww.case.edu/php/chet/bash/bashref.html)).

</details>

### The kernel's tables are files too

`ip route` gets its answer from the Linux kernel. You can read the same table, in the kernel's raw form, as a file:

```bash on:h1
cat /proc/net/route
cat /proc/net/arp
```

```text
Iface	Destination	Gateway 	Flags	RefCnt	Use	Metric	Mask		MTU	Window	IRTT                                                       
eth1	00000000	0101A8C0	0003	0	0	0	00000000	0	0	0                                                                               
eth0	001414AC	00000000	0001	0	0	0	00FFFFFF	0	0	0                                                                               
eth1	0001A8C0	00000000	0001	0	0	0	00FFFFFF	0	0	0                                                                               

IP address       HW type     Flags       HW address            Mask     Device
192.168.1.1      0x1         0x2         aa:c1:ab:de:d6:75     *        eth1
```

```figure
type: header
width: 8
title: "The Gateway field 0101A8C0 in /proc/net/route, byte by byte"
fields:
  - {name: "01", bits: 8, value: "1", about: "Last byte of the address: printed first"}
  - {name: "01", bits: 8, value: "1", about: "Third byte"}
  - {name: "A8", bits: 8, value: "168", about: "Second byte"}
  - {name: "C0", bits: 8, value: "192", highlight: true, about: "First byte of the address: printed last"}
```

Each line of `/proc/net/route` is one route, the same three routes `ip route` printed: `Iface` is the interface, `Destination` the network, `Gateway` the router to send through (zero for none). The addresses look strange because they are in **hexadecimal** (hex): numbers in base 16, written with the digits 0–9 and A–F. Two hex digits make one byte, so `C0` is 12 × 16 + 0 = 192, and `A8` is 10 × 16 + 8 = 168.

The kernel also prints the four bytes of each address in reverse order. `0101A8C0` split into bytes is `01 01 A8 C0`; read backwards, that is `C0.A8.01.01`, which is `192.168.1.1`, the gateway.

`/proc/net/arp` is the Address Resolution Protocol (ARP) cache. It holds the hardware address, the Media Access Control (MAC) address, that `h1` learned for each neighbor it has talked to (lab `basics-ethernet-arp`). Here there is one line: the gateway `192.168.1.1` on `eth1`, with its MAC address under `HW address`. Your MAC address will differ. The first fold below explains the other columns.

<details class="deeper"><summary>Going deeper: reading the other columns of the two tables</summary>

The `Flags` columns are bit fields, so read them in binary like a subnet mask (the values come from
the kernel's own header files):

| Table | Value | Bits set | Means |
|---|---|---|---|
| `/proc/net/route` | `0001` | `RTF_UP` | a usable route straight out of the interface (a connected subnet) |
| `/proc/net/route` | `0003` | `RTF_UP` + `RTF_GATEWAY` (2) | a usable route via a router: the `Gateway` column matters |
| `/proc/net/route` | `0005` | `RTF_UP` + `RTF_HOST` (4) | a route to one address, a /32 |
| `/proc/net/arp` | `0x2` | `ATF_COM` | complete: the MAC address is known |
| `/proc/net/arp` | `0x0` | none | incomplete: asked, no answer yet (`HW address` all zeros) |
| `/proc/net/arp` | `0x6` | `ATF_COM` + `ATF_PERM` (4) | complete and permanent: typed in by hand, never expires |

`Mask` is the subnet mask, reversed the same way (`00FFFFFF` is `255.255.255.0`), and
`HW type 0x1` means Ethernet. `Metric` is the route's metric: when two routes have the same prefix (destination
network), the lower one wins. `RefCnt` and `Use` are left over from older kernels and today's kernel always
prints `0` there; `MTU`, `Window` and `IRTT` show per-route settings that are `0` unless someone set
them on the route. These files are an old
interface kept for compatibility; `ip route` and `ip neigh` (`basics-linux-network-commands`) read a newer one, called
**netlink**, which also carries Internet Protocol version 6 (IPv6) and the extra neighbor states that `/proc/net/arp` can't show.

The trade-off between the two is the one this lab keeps meeting. A /proc table is text that any
tool, even cat, can read, but its layout is fixed and the reader must decode it, as the reversed
hexadecimal shows. Netlink is a socket interface for passing messages between the kernel and
programs ([netlink(7)](https://man7.org/linux/man-pages/man7/netlink.7.html)): a program needs code
to speak it. The lesson's own comparison is that a program speaking netlink is not tied to a fixed text layout.

</details>

<details class="deeper"><summary>Going deeper: settings you can read and write in /proc/sys</summary>

`/proc/sys` holds kernel settings as one-number files. The one every router needs is IP forwarding, which lets a machine pass packets between interfaces:

```bash on:r1
cat /proc/sys/net/ipv4/ip_forward
sysctl net.ipv4.ip_forward
```

```text
1
net.ipv4.ip_forward = 1
```

`sysctl` is a friendlier way to read and set the same file: the dots in its name are the slashes of the path. Many later labs use `sysctl`, for example to change how TCP behaves.

</details>

### What happened

`>` reconnected only stdout, so `ip route` wrote into the file and nothing appeared on the screen; run it again and the file is replaced, not added to (that is `>>`). `/proc/net/route` is not stored anywhere: each time a program reads it, the kernel writes out its current table. `ip route` reads the same data and prints it for people.

> **Think about it:** If `tail -f` shows nothing new for a minute, is the program writing the log stuck, or has it simply had nothing to say? How could you tell the difference?

```quiz
question: "You run ip route > /root/answers/routes.txt twice. What does the file hold?"
choices:
  - text: "One copy of the routing table: > empties the file before writing"
    correct: true
    why: ">> would add to the end and leave two copies."
  - text: "Two copies, one after the other"
    why: "That's >>. A single > replaces what was there."
  - text: "Nothing, because the second run finds the file in use"
    why: "The shell simply truncates and rewrites it."
```

```quiz
question: "ls /nosuch > /tmp/out.txt still prints an error on the screen. Why?"
choices:
  - text: "Errors go to stderr, and > redirects only stdout; 2> sends stderr to a file"
    correct: true
    why: "The shell wires the two streams separately before the program starts."
  - text: "ls ignores redirection when it fails"
    why: "ls never knows; the shell set up the redirection."
  - text: "/tmp isn't writable"
    why: "The file was created (empty). The error simply wasn't on stdout."
```

```quiz
question: "/proc/net/route shows the gateway as 0101A8C0. Which address is it?"
choices:
  - text: "192.168.1.1: read the hex bytes backwards, C0.A8.01.01"
    correct: true
    why: "The kernel prints the bytes in reverse order; C0 is 192 and A8 is 168."
  - text: "1.1.168.192"
    why: "That converts the bytes but forgets to reverse their order."
  - text: "16,885,952, a counter"
    why: "It's an address in hexadecimal, not a counter."
```

<details class="deeper"><summary>Going deeper: where redirection, standard error and /proc came from</summary>

**Redirection.** `shell-primer` tells where redirection came from, in Going deeper: where redirection and pipes came from.

**Standard error.** Standard error came later than the other two channels, to fix a real problem. Programs used to print their complaints on standard output, which caused trouble when output went to a file and became intolerable once it went into another program. People put up with it through the Sixth Edition; shortly after, Ritchie "cut the Gordian knot by introducing the standard error file" ([McIlroy, A Research UNIX Reader](https://mcilroy.cs.dartmouth.edu/reader.pdf)). Ritchie and Thompson's 1978 revision of their paper gives the reason: with output sent to a file, error messages stay on the terminal and don't silently end up in that file ([Ritchie and Thompson, 1978](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/cacm.html)).

**/proc.** The research Unix at Bell Labs had a /proc of running programs too, Killian's /proc, as McIlroy records ([McIlroy, A Research UNIX Reader](https://mcilroy.cs.dartmouth.edu/reader.pdf)).

</details>

## Summary

- Settings, logs and the kernel's live tables can all be read as plain text files, so a few reading commands go a long way.
- Choose the reading tool by the question: cat for a short file, less or head for a long one, tail -f for one that grows, and grep for the lines you need.
- Every program starts with standard input, standard output and standard error open. The shell can connect them elsewhere, and the program never knows.
- A single > replaces a file and >> adds to it. Errors go to standard error, so they still reach the screen unless you use 2>.
- A pipe makes one program's output the next one's input. You used one to count the UDP lines in a list of services.
- A count is only as good as its pattern, so look at the lines before you trust the number. A pipeline reports only its last command's exit status.
- You saved h1's routing table to a file, and read the same routes from /proc, where the kernel prints each address in hexadecimal with its bytes reversed.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Standard input | The channel a program reads from, normally the keyboard | Standard input, standard output, standard error |
| Standard output | The channel a program writes its results to, normally the screen | Standard input, standard output, standard error |
| Standard error | The separate channel for error messages, also the screen by default | Standard input, standard output, standard error |
| Pipe | A connection that makes one command's standard output the next one's standard input | Standard input, standard output, standard error |
| Filter | A program that reads its standard input, changes it and writes its standard output | Standard input, standard output, standard error |
| Comment | A line starting with # that is for people and ignored by programs | Part 1 |
| Redirection | Connecting a program's input or output to a file | Part 3 |
| File descriptor | The number of an open channel: 0 for input, 1 for output, 2 for errors | Part 3 |
| Management network | The hidden network PYITE uses to reach each node, on eth0 | Part 3 |
| Hexadecimal | Numbers in base 16, written with 0–9 and A–F; two digits make one byte | Part 3 |
| ARP cache | The kernel's table of the hardware address learned for each neighbor | Part 3 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check shell-first-steps-files-and-pipes
```

## Security lens

- Logs and settings files are where an attacker looks first: `/etc/hosts` and `/etc/resolv.conf` decide where names lead, so changing one line sends traffic somewhere else.
- Attackers who get in also edit logs to hide; a log that suddenly stops growing, or has a gap in its times, deserves a look.
- Notice it: `ls -l /etc/hosts /etc/resolv.conf` shows when each last changed; `grep` the logs for lines you do not expect.
- Mind your own redirections too. bash empties an existing file as soon as it sets up a single >, before the command even runs, so a slip such as aiming > at a settings file as root destroys that file whatever the command does. bash's noclobber option makes > refuse to overwrite an existing regular file ([Bash Reference Manual §3.6.2](https://tiswww.case.edu/php/chet/bash/bashref.html)).
- Stop it: only root may write these files (lab 3), and real networks copy logs to a separate server as they are written, so editing the local copy hides nothing.

## Further consideration

1. Why do you think the kernel shows `/proc/net/route` in reversed hexadecimal instead of the dotted form `ip route` prints?
2. A pipe chain gave you a number. What would you check to be sure the number counts what you meant?

## Reference

- [GNU Bash manual, §3.2.3 Pipelines and §3.6 Redirections](https://www.gnu.org/software/bash/manual/bash.html): `|`, `>`, `>>` and `2>` (Parts 2 and 3)
- [proc(5)](https://man7.org/linux/man-pages/man5/proc.5.html): `/proc/net/route`, `/proc/net/arp` and `/proc/sys` (Part 3); /proc as a pseudo-filesystem over kernel data structures (Concepts)
- [protocols(5)](https://man7.org/linux/man-pages/man5/protocols.5.html) and [services(5)](https://man7.org/linux/man-pages/man5/services.5.html): the formats of `/etc/protocols` and `/etc/services` (Parts 1 and 2)
- [IANA protocol numbers](https://www.iana.org/assignments/protocol-numbers/protocol-numbers.xhtml): the registry `/etc/protocols` is copied from (Part 1)
- [resolv.conf(5)](https://man7.org/linux/man-pages/man5/resolv.conf.5.html): the `nameserver`, `search` and `options` lines (Part 1)
- [ping(8), iputils](https://man7.org/linux/man-pages/man8/ping.8.html): the 56 data bytes, the 8-byte ICMP header and `-D` timestamps in the pinger's log (Part 1)
- [GNU Coreutils manual, head invocation](https://www.gnu.org/software/coreutils/manual/html_node/head-invocation.html): `-n` and the older short form `head -5` (Part 1)
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): `default via`, `proto kernel`, `scope link` and `src` in `ip route` output (Part 3)
- [pipe(7)](https://man7.org/linux/man-pages/man7/pipe.7.html): pipe capacity, blocking writers and SIGPIPE, the capacity before and since Linux 2.6.11, and PIPE_BUF atomic writes (pipes fold)
- [Linux `include/uapi/linux/route.h`](https://github.com/torvalds/linux/blob/master/include/uapi/linux/route.h) and [`if_arp.h`](https://github.com/torvalds/linux/blob/master/include/uapi/linux/if_arp.h): the `RTF_*` route flags and `ATF_*` ARP flags (kernel tables fold)
- [BusyBox command help](https://busybox.net/downloads/BusyBox.html): `grep`, `head`, `tail`, `sort`, `uniq`, `wc` on the lab hosts
- [Linux `net/ipv4/fib_trie.c`, `fib_route_seq_show()`](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/fib_trie.c): how `/proc/net/route` prints each column (`RefCnt` and `Use` always 0) (kernel tables fold)
- [GNU grep manual, §2.1.7 Other Options](https://www.gnu.org/software/grep/manual/grep.html#Other-Options): `--line-buffered` (pipes fold)
- [Dennis M. Ritchie, "The Evolution of the Unix Time-sharing System"](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html), Language Design and Programming Methodology conference, Sydney, September 1979: the linear limit of pipelines (Concepts)
- [D. M. Ritchie and K. Thompson, "The UNIX Time-Sharing System"](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/cacm.html), Communications of the Association for Computing Machinery, July 1974, in its 1978 Bell System Technical Journal revision: devices as special files and the three gains, the shell handling redirection, descriptors 0, 1 and 2 and why errors stay on the terminal, filters and the alternatives to pipes (Concepts, Part 3 Going deeper)
- [M. Douglas McIlroy, "A Research UNIX Reader: Annotated Excerpts from the Programmer's Manual, 1971-1986"](https://mcilroy.cs.dartmouth.edu/reader.pdf): Killian's /proc, standard error added after the Sixth Edition, grep's origin, wc and sort as filters, the first one-descriptor pipes (Going deeper folds of Parts 1 to 3, pipes fold)
- [Wikipedia, grep](https://en.wikipedia.org/wiki/Grep): McMahon and The Federalist Papers, as cited there to Kernighan (Part 1 Going deeper)
- [M. D. McIlroy, E. N. Pinson and B. A. Tague, "UNIX Time-Sharing System: Foreword"](https://archive.org/details/bstj57-6-1899), Bell System Technical Journal, July-August 1978: the maxim that every program's output may become another's input and the advice against stringently columnar or binary input formats (Concepts, Introduction)
- [Bash Reference Manual, on the bash maintainer's site](https://tiswww.case.edu/php/chet/bash/bashref.html): §3.2.3 each pipeline stage in its own process and the pipeline's exit status, §3.6 the order of redirections, §3.6.2 truncation by > and noclobber (Parts 2 and 3, Security lens)
- [tail(1), GNU coreutils](https://man7.org/linux/man-pages/man1/tail.1.html): -f following the descriptor, rotated logs, and following by name with -F (Part 1)
- [netlink(7)](https://man7.org/linux/man-pages/man7/netlink.7.html): the sockets-based interface between the kernel and user-space programs (kernel tables fold)
