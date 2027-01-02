# Reading the journal with journalctl

## Introduction

**What the journal is, in short.** The primer, `logs-primer`, tells the whole story: syslog, the text-line logging Unix has used since the early 1980s, and the journal that systemd's developers designed in 2011 to replace its unchecked lines with named fields. On a systemd server the journal is where every service's messages end up, and `journalctl` is the program that reads it back (journalctl(1)).

**The problem this lab solves.** A busy server writes thousands of entries a day, and the one you need sits among them. Scrolling doesn't scale. The journal was built to be asked questions instead: its authors stored each entry as fields so that it could be indexed, and finding one service's entries doesn't mean reading every line ([the 2011 design](https://docs.google.com/document/d/1IC9yOXj7j6cdLLxWEBAGRL6wl97tFxgjLUEHIX3MSTs/pub)). This lab is about asking those questions: by service, by priority, by time and by any field.

**Where it's used today.** systemd replaced the older init system in Debian 8, released on 25 April 2015 ([Debian project history](https://www.debian.org/doc/manuals/project-history/detailed.en.html)), and its journal came with it. Since Debian 12, rsyslog and its text files are no longer installed by default, and the release notes point you to `journalctl` to read log messages instead ([Debian 12 release notes, §5.1.7](https://www.debian.org/releases/bookworm/amd64/release-notes/ch-information.en.html)). So on a new Debian server, `journalctl` is the first place to look.

**Where this lab fits.** This is the first hands-on lab of the module, and lab 1 of a series of four, `logs-journal`. Later labs are named by number here: lab 2 (`logs-journal-persistent`) keeps the journal on disk, lab 3 (`logs-journal-syslog`) sends messages to text files and a log server, and lab 4 (`logs-journal-rotation`) rotates log files.

## Before you start

- `logs-primer`: what the journal is, priorities and facilities.
- `systemd-units-services`: units, services and `systemctl status`.

## Scenario

It's Monday morning, and three people have questions about `srv1`:

- Accounts say one batch of payments never went through. They want its number.
- A customer, C-2291, says they were refunded several times. They want to know how often.
- Your manager asks you to note in the server's own log that you looked into both.

Every answer is already written down on `srv1`, in its **journal**. The trouble is that it sits among thousands of other lines. In this lab you learn to ask the journal precise questions instead of scrolling.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation that also collects logs (labs 3 and 4) | `eth1` `192.168.1.20/24` |

> **What's real here.** The journal, `systemd-journald` and `journalctl` on `srv1` are the real programs, working as on any Debian server. Two things are stand-ins:
>
> - The services you read about, `ledger` (payments), `mailer` (mail) and `refunds`, are small scripts the lab installed when `srv1` started. They write made-up lines, but they reach the journal the way a real service's lines do.
> - `srv1` is a container, not a whole computer. It shares the kernel of the lab's virtual machine (VM) with every other lab. So the kernel's messages in its journal are the VM's, not `srv1`'s. "A container's journal", below, says what that changes.

## Concepts for this lab

The primer, `logs-primer`, explains the journal in depth. This lab needs four ideas from it.

### One journal, many writers

**The plain idea.** Many programs want to log, and one service collects it all. On a systemd system that service is `systemd-journald` (journald for short). It stores everything in one database, the journal, and `journalctl` reads it back.

**Why one collector.** The journal's authors found plain syslog thin on detail: its messages carry little more than a facility, a priority, a time stamp and a process tag, passed in by the program and not verified. They gave the journal one daemon that takes in kernel messages, syslog messages, service output and more, and stores them together with extra data about each entry ([the 2011 design](https://docs.google.com/document/d/1IC9yOXj7j6cdLLxWEBAGRL6wl97tFxgjLUEHIX3MSTs/pub)).

A kernel message about a failing disk sitting next to the database error it caused is this lesson's example of why that helps. The cost of one collector is that everything passes through it, so a flood from one program becomes everybody's problem unless something limits it.

journald takes in four kinds of message (systemd-journald.service(8)):

- what services print on their standard output and standard error;
- messages sent through the older syslog interface, by the `logger` command or by a program calling the C library's syslog(3) function;
- messages sent with journald's own interface;
- the kernel's messages.

A name with a number in brackets, such as journalctl(1), is a manual page and its section; each one used here is linked under Reference.

**An entry is a set of fields.** Each entry is a list of `NAME=value` pairs. `MESSAGE` holds the text you normally read. journald adds fields of its own, which start with an underscore: `_PID` (the process number), `_UID` (the user), `_SYSTEMD_UNIT` (the service) and `_HOSTNAME`. systemd.journal-fields(7) calls these **trusted fields**, because a program can't fake them. A program may also add fields of its own. On `srv1`, `refunds` adds `CUSTOMER=`.

**Why fields and not lines.** A line of text is easy for a person and hard for a program: to find a customer number you must guess where in the sentence it sits, and the guess breaks when somebody rewords the message. A named field doesn't move. (This is the lesson's own reasoning.) The price is that somebody has to add it.

Nothing on this server would let you count refunds per customer in Part 2 if the writer of that service hadn't sent the customer as a field of its own.

### Priority, in eight steps

**The plain idea.** Every entry says how serious it is, as a number from 0 to 7. A smaller number is more serious. The names come from syslog, written down in Request for Comments (RFC) 5424:

| Number | Name | Meaning |
|---|---|---|
| 0 | `emerg` | the system is unusable |
| 1 | `alert` | act now |
| 2 | `crit` | critical |
| 3 | `err` | error |
| 4 | `warning` | warning |
| 5 | `notice` | normal but significant |
| 6 | `info` | informational |
| 7 | `debug` | debugging detail |

When you filter by priority, you name the least serious level you want. `journalctl -p err` shows `err` and everything more serious, 0 to 3. `-p warning..err` shows just that range (journalctl(1)).

**How a service sets its priority.** A line a service prints is `info` by default. If the line starts with a priority number in angle brackets, systemd uses that number instead: `<3>` means `err`. The setting behind this is `SyslogLevelPrefix=` in systemd.exec(5), and it is on by default. That is how `ledger` marks its rejected batch.

**An idea borrowed from the kernel.** The number in angle brackets wasn't invented for services. The kernel has long marked its own messages that way, and systemd's manual says its version is similar to the kernel's ([sd-daemon(3)](https://manpages.debian.org/trixie/libsystemd-dev/sd-daemon.3.en.html)). What this buys is that the smallest script can log properly: it prints a line, and needs no logging library.

What it costs is that a script which doesn't bother gets the default for everything. Its worst failure is then stored as plain information, and a search for errors walks past it.

### Who may read it

Each user may read their own entries. The whole system journal is readable by root and by members of the groups `systemd-journal`, `adm` and `wheel` (journalctl(1)). An administrator who needs logs but not root can be put in one of those groups. In this lab you are root.

**Why the split per user.** On Unix, permission to read is given for a whole file. If all entries sat in one file, letting you see your own would let you see everyone's. So journald writes the entries of each person who logs in to a file of their own, and gives that person access to just that one ([journald.conf(5)](https://manpages.debian.org/trixie/systemd/journald.conf.5.en.html)). System services' entries stay in the system file. By default only root and members of a few groups, such as systemd-journal and adm, can read the system journal and other users' journals ([journalctl(1)](https://manpages.debian.org/trixie/systemd/journalctl.1.en.html)).

<details class="deeper"><summary>Going deeper: how the journal finds an entry quickly</summary>

A journal file is mostly written at its end, like an ordinary log. What it adds is indexes ([Journal File Format](https://systemd.io/JOURNAL_FILE_FORMAT/)). Each distinct field and value, such as one service's name, is stored once, and the file keeps lists of the entries that contain it. To answer "this service, these ten minutes", journalctl looks the name up, follows its list, and jumps through it by halves until it reaches the right time.

Writing mostly at the end has a second benefit: damage tends to stay small. If journald finds a damaged file, it sets the file aside and starts a new one, and readers skip the part they can't use. They read all the files together and merge the entries by time. That is why you never have to name a file.

</details>

### A container's journal

`srv1` is a container on the shared VM, so its journal mixes two sources:

- `srv1`'s own services, which are `srv1`'s alone.
- The kernel's messages, which are the VM's. `journalctl -k` shows them: network interfaces of other labs coming and going, sometimes another lab's program killed for using too much memory.

The kernel also explains boots. journald labels each boot with an identifier that comes from the kernel, and the VM's kernel started days ago. So `journalctl --list-boots` lists one boot only, however often `srv1` restarts. On a real server each start is a boot of its own, and `journalctl -b -1` shows the previous one.

## Part 1 — One service, one priority

### The idea

**Why filter.** `journalctl` with no options prints everything, oldest first. On a busy server that is tens of thousands of lines. Scrolling through them is slow, and easy to get wrong.

**How.** Each option you add is a filter, and filters combine with "and". These are the ones this lab uses:

| Option | Keeps |
|---|---|
| `-u NAME` | entries from one unit (a service such as `ledger.service`) |
| `-p LEVEL` | entries at that priority or more serious |
| `-t TAG` | entries with that syslog identifier, the tag a program gives itself |
| `--since`, `--until` | entries inside a time window |
| `-n N` | only the newest N entries |
| `-f` | keeps running and prints new entries as they arrive, like `tail -f` |

**The habit worth building.** Start wide with one filter, look at what came back, then add the next. If you add three at once and get nothing, you can't tell whether nothing happened or one filter was wrong. The order of the options doesn't matter to journalctl. It matters to you, because each step tells you something. (This is the lesson's own advice, not the manual's.)

The card shows two of these filters narrowing the journal down, one at a time.

```show
title: "Two filters, one answer"
text: "Step through Part 1's three journalctl commands on srv1: one unit, one priority, then both together."
simplifies: "Output from this lab's run; the kernel lines are cut at their first fields (…)."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "logs-journal-journalctl Part 1 on srv1 (this lab's run)"}
simulate:
  - caption: "-u ledger.service keeps one unit's entries, and -n 5 the last five. ledger posts a batch every two seconds, mostly at priority info, and one batch was rejected."
    run:
      cmd: journalctl -u ledger.service -n 5 --no-pager
      out: |
        Dec 15 17:22:23 srv1 ledger[163]: batch 4467 posted
        Dec 15 17:22:25 srv1 ledger[163]: batch 4468 posted
        Dec 15 17:22:27 srv1 ledger[163]: batch 4469 posted
        Dec 15 17:22:29 srv1 ledger[163]: batch 4470 posted
        Dec 15 17:22:31 srv1 ledger[163]: batch 4471 rejected: checksum mismatch, nothing was posted
      hl: {"batch 4471 rejected": warn}
  - caption: "-p err keeps priority err and worse, from every writer: the kernel's out-of-memory kills, mailer's relay errors and ledger's rejected batch. Still too much for one question."
    run:
      cmd: journalctl -p err -n 5 --no-pager
      out: |
        Dec 15 17:22:10 srv1 kernel: Memory cgroup out of memory: Killed process 3445853 (cachesvc) …
        Dec 15 17:22:11 srv1 mailer[164]: relay mail.example.net refused the connection, will retry
        Dec 15 17:22:12 srv1 kernel: Memory cgroup out of memory: Killed process 3468769 (cachesvc) …
        Dec 15 17:22:31 srv1 mailer[164]: relay mail.example.net refused the connection, will retry
        Dec 15 17:22:31 srv1 ledger[163]: batch 4471 rejected: checksum mismatch, nothing was posted
      hl: {"ledger[163]": warn, "mailer[164]": muted, "kernel:": muted}
  - caption: "Both filters together: entries that match the unit and the priority. One line is left, the answer. Nothing was deleted: a filter changes what you see, not what the journal holds."
    run:
      cmd: journalctl -u ledger.service -p err --no-pager
      out: "Dec 15 17:22:31 srv1 ledger[163]: batch 4471 rejected: checksum mismatch, nothing was posted"
      hl: {"batch 4471 rejected: checksum mismatch": ok}
```

First look at each filter on its own: `ledger`'s newest entries, then the newest errors from anywhere on `srv1`.

```bash on:srv1
journalctl -u ledger.service -n 5 --no-pager
journalctl -p err -n 5 --no-pager
```

- `-u ledger.service`: only entries from the `ledger` service.
- `-p err`: only entries at `err` or more serious.
- `-n 5`: only the newest five entries, still printed oldest first.
- `--no-pager`: print straight to the terminal. Without it, journalctl opens long output in a pager, `less`, where you scroll and press `q` to leave.

```text
Dec 15 17:22:23 srv1 ledger[163]: batch 4467 posted
Dec 15 17:22:25 srv1 ledger[163]: batch 4468 posted
Dec 15 17:22:27 srv1 ledger[163]: batch 4469 posted
Dec 15 17:22:29 srv1 ledger[163]: batch 4470 posted
Dec 15 17:22:31 srv1 ledger[163]: batch 4471 rejected: checksum mismatch, nothing was posted
Dec 15 17:22:10 srv1 kernel: Memory cgroup out of memory: Killed process 3445853 (cachesvc) total-vm:109892kB, …
Dec 15 17:22:11 srv1 mailer[164]: relay mail.example.net refused the connection, will retry
Dec 15 17:22:12 srv1 kernel: Memory cgroup out of memory: Killed process 3468769 (cachesvc) total-vm:60736kB, …
Dec 15 17:22:31 srv1 mailer[164]: relay mail.example.net refused the connection, will retry
Dec 15 17:22:31 srv1 ledger[163]: batch 4471 rejected: checksum mismatch, nothing was posted
```

Each line has four parts. Take `Dec 15 17:22:23 srv1 ledger[163]: batch 4467 posted`:

| Part | Here | Means |
|---|---|---|
| time | `Dec 15 17:22:23` | when the entry was logged |
| host | `srv1` | the machine that logged it |
| identifier and process | `ledger[163]` | the program's tag, and its process number in brackets |
| message | `batch 4467 posted` | the `MESSAGE` field |

The first five lines are `ledger`'s: one batch every two seconds, and batch 4471 rejected. The next five are the errors, and they come from three sources: `ledger`, `mailer` and the `kernel`. Your times and process numbers will differ.

The `kernel` lines are the VM's (Concepts): a process called `cachesvc` in another lab hit its memory limit. They show why a priority alone is a poor filter on a shared or busy machine: other errors crowd in.

**Predict.** `ledger` keeps running after you look. If you run the Task 1 command again in five minutes, will you still see exactly one line? Why?

**Task 1.** Find the number of the batch `ledger` rejected and write just the number into `/root/answers/rejected-batch`:

```bash on:srv1
journalctl -u ledger.service -p err --no-pager
```

Type your answer line yourself, your answer in place of `NUMBER`: `echo NUMBER > /root/answers/rejected-batch`

The command combines both filters. In the answer line, `>` writes the text into the file, replacing anything in it.

### What happened

```text
Dec 15 17:22:31 srv1 ledger[163]: batch 4471 rejected: checksum mismatch, nothing was posted
```

Two filters, combined with "and", left one service's errors: one line, batch 4471.

You may see more than one line, all for batch 4471. `ledger` counts its batches in a loop, so the same rejected batch comes round again every so often and is logged again.

### A time window

Often the question comes with a time: "payments were slow between 10:01 and 10:02, what was `ledger` doing?" Two more filters answer it:

- `--since` and `--until` keep the entries inside a time window. They take times such as `"2026-12-15 09:00:30"`, words such as `today` and `yesterday`, or relative times like `"-10min"` (journalctl(1)). So `journalctl -u ledger.service --since "-10s"` shows just the last ten seconds. Put a time with a space in it in quotes, so the shell passes it as one word.
- `-f` (follow) waits for new entries and prints each one as it arrives, like `tail -f`. It keeps running until you press Ctrl-C. It is how you watch a problem happen, or wait for a message you know is coming.

On `srv1`, a small monitor made for the lab, tagged `monitor`, writes one warning one to two minutes after the lab starts (the lab picks the delay at random). It names a 30-second window in which payments were slow. Which of `ledger`'s batches fall inside it depends on that delay, so the answer is yours.

**Two clocks in every entry.** Filtering by time is only as good as the clock. A server whose clock was corrected in the night can show an effect before its cause. The journal therefore records two times: the clock on the wall, and the time since the machine started, together with that boot's identifier ([the 2011 design](https://docs.google.com/document/d/1IC9yOXj7j6cdLLxWEBAGRL6wl97tFxgjLUEHIX3MSTs/pub)). The second one can't jump back within a boot. For this task the wall clock is enough, because one machine wrote both the report and the batches.

**Task 2.** Find the window `monitor` reports, then write the first and the last batch number `ledger` logged inside it into `/root/answers/slow-window`, first one first.

First, follow `monitor`'s entries. If the report is already there, it prints straight away; if not, it appears within two minutes of the lab's start. Press Ctrl-C once you have it:

```bash on:srv1
journalctl -t monitor -f
```

- `-t monitor`: only entries tagged `monitor`.
- `-f`: print the newest entries, then keep waiting for more.

```text
Dec 26 02:48:37 srv1 monitor[1235]: payments were slow from 2026-12-26 02:47:47 to 2026-12-26 02:48:17
```

The window ended 20 seconds before `monitor` wrote about it, as reports about the past do. Your times will differ.

Then ask for `ledger`'s entries inside that window. Copy the two times from your own report in place of `FROM` and `TO`, keeping the quotes:

```text
journalctl -u ledger.service --since "FROM" --until "TO" --no-pager
```

In the run shown here, that was `journalctl -u ledger.service --since "2026-12-26 02:47:47" --until "2026-12-26 02:48:17" --no-pager`:

```text
Dec 26 02:47:47 srv1 ledger[258]: batch 4481 posted
Dec 26 02:47:49 srv1 ledger[258]: batch 4461 posted
Dec 26 02:47:51 srv1 ledger[258]: batch 4462 posted
...
Dec 26 02:48:09 srv1 ledger[258]: batch 4471 rejected: checksum mismatch, nothing was posted
Dec 26 02:48:11 srv1 ledger[258]: batch 4472 posted
Dec 26 02:48:13 srv1 ledger[258]: batch 4473 posted
Dec 26 02:48:15 srv1 ledger[258]: batch 4474 posted
```

The `...` stands for the eight batches in between, 4463 to 4470, two seconds apart.

Type your answer line yourself, the two numbers in place of `FIRST` and `LAST`: `echo "FIRST LAST" > /root/answers/slow-window`

The check reads the same window from `monitor`'s report, asks the journal for `ledger`'s batches inside it, and compares the first and last with yours.

### What happened

The two times cut fifteen of `ledger`'s entries out of the journal, one every two seconds, from 02:47:47 to 02:48:15. In that run the answer was `4481 4474`.

**The first number is larger than the last.** `ledger` counts up to 4481 and then starts again at 4461, and the window began on the very last batch of a round. That is why the answer is the batches the journal holds in the window, not a range you could work out from the numbers.

**Where the window ends.** `--since` shows entries on or after its time and `--until` entries on or before its time (journalctl(1)). The check gives the journal the same two times, so it draws the line exactly where yours did.

```quiz
question: "journalctl -p warning shows which entries?"
choices:
  - text: "warning, err, crit, alert and emerg: priority 4 and every more serious one"
    correct: true
    why: "A single level shows that level and all lower numbers, which are more important (journalctl(1))."
  - text: "Only warning"
    why: "That would be -p warning..warning."
  - text: "warning and everything less serious, down to debug"
    why: "Lower numbers are more serious, and -p keeps those."
```

## Part 2 — Every field of an entry

### The idea

**Why.** The line you normally see shows only a few fields. Sometimes the field you need, such as a customer number, isn't among them. Then the plain view can't tell two entries apart.

**How.** Three tools get at the other fields (journalctl(1)):

- `-o verbose` prints every field of each entry, one per line.
- `-o json` prints the same fields as JSON (JavaScript Object Notation), one object per entry, for scripts to read.
- Any field can be a filter. `journalctl CUSTOMER=C-2291` keeps the entries whose `CUSTOMER` field has that value. `journalctl -F CUSTOMER` lists each value the field takes.

```show
title: "An entry is a set of fields"
text: "Step through one refunds entry as -o verbose prints it: the fields the program sent, the fields journald added, and a match on one field."
simplifies: "From this lab's run; the cursor line is shortened, and the entry's other trusted fields are left out."
scene: {type: table, from: "logs-journal-journalctl Part 2 on srv1: journalctl -o verbose, -F, CUSTOMER= (this lab's run)"}
tables:
  "one refunds entry":
    columns: [field, value, set by]
    rows:
      - [MESSAGE, refund issued, the program]
      - [SYSLOG_IDENTIFIER, refunds, the program]
      - [PRIORITY, "5 (notice)", the program]
      - [CUSTOMER, C-5012, the program]
      - [_PID, "194", journald (trusted)]
      - [_COMM, logger, journald (trusted)]
      - [_UID, "0", journald (trusted)]
      - [_HOSTNAME, srv1, journald (trusted)]
      - [_TRANSPORT, journal, journald (trusted)]
  "journalctl CUSTOMER=C-2291":
    columns: [_PID, line]
    rows: []
simulate:
  - caption: "The program sent four fields of its own: the text, its name, a priority, and a field the shop made up, CUSTOMER. Any program can send any field it likes."
    mark: {"one refunds entry": {MESSAGE: info, SYSLOG_IDENTIFIER: info, PRIORITY: info, CUSTOMER: info}}
  - caption: "journald added the trusted fields, the ones that start with _: the process number, the command (logger), the user, the host and how the entry arrived. It takes them from the kernel, so the sender can't fake them."
    mark: {"one refunds entry": {MESSAGE: null, SYSLOG_IDENTIFIER: null, PRIORITY: null, CUSTOMER: null, _PID: ok, _COMM: ok, _UID: ok, _HOSTNAME: ok, _TRANSPORT: ok}}
  - caption: "journalctl -F CUSTOMER lists every value the field has in the journal: C-5012, C-3310, C-2291 and C-1043. Each is an index journald can search."
    mark: {"one refunds entry": {_PID: null, _COMM: null, _UID: null, _HOSTNAME: null, _TRANSPORT: null, CUSTOMER: warn}}
  - caption: "A match, CUSTOMER=C-2291, returns only the entries with that value: three refunds, from three processes. Entries for other customers, and entries with no CUSTOMER at all, are left out."
    tables: {"journalctl CUSTOMER=C-2291": {set: [["178", "17:22:11 refunds: refund issued"], ["186", "17:22:11 refunds: refund issued"], ["192", "17:22:11 refunds: refund issued"]]}}
```

Look at the refunds first in the plain view, then at one entry in full:

```bash on:srv1
journalctl -t refunds --no-pager
journalctl -t refunds -n 1 -o verbose --no-pager
```

- `-t refunds`: only entries whose tag (`SYSLOG_IDENTIFIER`) is `refunds`.
- `-n 1 -o verbose`: the newest entry only, with every field.

```text
Dec 15 17:22:11 srv1 refunds[173]: refund issued
Dec 15 17:22:11 srv1 refunds[178]: refund issued
…  (seven lines in all)
Tue 2026-12-15 17:22:11.086849 UTC [s=042ecad38fbb4f738db08b65a8ad7a44;i=e35;b=13c7f5bf…]
    _UID=0
    _GID=0
    _BOOT_ID=13c7f5bf807c4262b789a5aa7278005a
    _MACHINE_ID=ce5c3aa98b4e4e79ab676166c15fdbe7
    _HOSTNAME=srv1
    PRIORITY=5
    _TRANSPORT=journal
    MESSAGE=refund issued
    SYSLOG_IDENTIFIER=refunds
    _COMM=logger
    CUSTOMER=C-5012
    _PID=194
```

The plain view gives seven identical lines, "refund issued". Nothing in them says which customer each was for.

The verbose view shows why. Its first line is the entry's time, to the microsecond, followed by its cursor in brackets: the entry's position in the journal. The fields follow, one per line (systemd.journal-fields(7)):

| Field | Value | Set by | Means |
|---|---|---|---|
| `_UID`, `_GID` | `0`, `0` | journald | the user and group the sender ran as: root |
| `_BOOT_ID` | `13c7f5bf…` | journald | which boot this entry belongs to (the same as `b=` in the cursor) |
| `_MACHINE_ID` | `ce5c3aa9…` | journald | the machine the entry came from |
| `_HOSTNAME` | `srv1` | journald | the sender's host name |
| `PRIORITY` | `5` | `refunds` | `notice` |
| `_TRANSPORT` | `journal` | journald | how it came in: journald's own interface |
| `MESSAGE` | `refund issued` | `refunds` | the text the plain view shows |
| `SYSLOG_IDENTIFIER` | `refunds` | `refunds` | the tag that `-t` matched |
| `_COMM` | `logger` | journald | the name of the program that really sent it |
| `CUSTOMER` | `C-5012` | `refunds` | the field the plain view hides |
| `_PID` | `194` | journald | the sender's process number |

`_COMM=logger` shows a trusted field at work. The tag says `refunds`, but the program that sent the entry was `logger`: the lab's setup script used `logger --journald` to write these entries with their extra field.

**What the cursor is for.** Text logs have line numbers, but those change when a file is rotated. The cursor names one entry for good. A program that copies the journal elsewhere can note the last cursor it handled and carry on from there after a restart, without missing entries or sending any twice. The design gives it as a way to refer to an entry exactly ([the 2011 design](https://docs.google.com/document/d/1IC9yOXj7j6cdLLxWEBAGRL6wl97tFxgjLUEHIX3MSTs/pub)); the copying program is this lesson's example.

**Predict.** How will you count the refunds for C-2291 without reading every entry's fields by hand?

**Task 3.** Write the number of refunds issued to customer C-2291 into `/root/answers/c2291-refunds`:

```bash on:srv1
journalctl -F CUSTOMER
journalctl CUSTOMER=C-2291 --no-pager
```

Type your answer line yourself, your answer in place of `NUMBER`: `echo NUMBER > /root/answers/c2291-refunds`

- `-F CUSTOMER`: list each value the `CUSTOMER` field takes, once each.
- `CUSTOMER=C-2291`: a field match; only entries with that value.
- As in Task 1, replace `NUMBER` with your count before pressing Enter.

### What happened

```text
C-5012
C-3310
C-2291
C-1043
Dec 15 17:22:11 srv1 refunds[178]: refund issued
Dec 15 17:22:11 srv1 refunds[186]: refund issued
Dec 15 17:22:11 srv1 refunds[192]: refund issued
```

The first four lines are `-F`'s list: four different customers had refunds. The last three are the match: C-2291 had three of the seven refunds. The other four went to C-1043 (two), C-3310 and C-5012.

A match on a field uses the journal's index, so it stays fast on a journal of millions of entries. `grep` would have to read them all.

Matches combine in two ways. Matches on different fields mean "and". Two matches on the same field mean "or": `CUSTOMER=C-2291 CUSTOMER=C-1043` gives both customers' refunds.

`-o json` gives the same fields to a script. `journalctl CUSTOMER=C-2291 -o json | jq -r .MESSAGE` would print the texts, if the JSON tool `jq` were installed (it isn't on `srv1`).

```quiz
question: "A program writes MESSAGE=ok and _PID=1 into the journal. What does the journal store as _PID?"
choices:
  - text: "The program's real process identifier: journald sets trusted fields itself"
    correct: true
    why: "Fields starting with _ are added by journald and can't be set by the client (systemd.journal-fields(7))."
  - text: "1, as the program sent it"
    why: "That would let any program pose as systemd; the journal doesn't accept it."
  - text: "Both values, as two fields"
    why: "Trusted fields come from journald only."
```

## Part 3 — Writing to the journal yourself

### The idea

**Why.** Scripts and administrators log too. A note in the journal sits next to the events it explains, with a time on it, where anyone reading the journal will find it.

**What makes a good note.** Write it for a stranger reading at night: what you looked at, what you changed, and why. The journal adds the time, the host and the user for you, so leave those out. Remember who can read it, too. A note stays as long as the journal keeps it, so it is no place for a password or a customer's details.

**How.** Two commands write to the journal:

- `logger` sends one line through the syslog interface (logger(1)). `-t` gives it a tag. `-p facility.priority` sets two things: which part of the system the line is from (the facility, such as `user`) and how serious it is.
- `systemd-cat -t TAG -p PRIORITY command` runs a command and sends its output to the journal (systemd-cat(1)).

On the way in, `logger` packs the facility and priority into one number, the priority value: facility × 8 + priority. `user` is facility 1 and `notice` is priority 5, so `user.notice` travels as `<13>`. journald unpacks it into two fields. The card follows one note.

```show
title: "logger's line, on its way into the journal"
text: "Step through how a syslog message becomes a journal entry with fields."
simplifies: "The syslog socket and journald's parsing are one hop each."
stage:
  nodes:
    you: {at: [60, 140], icon: "⌨", label: "logger -t change-note"}
    sock: {at: [280, 140], kind: switch, label: "/dev/log"}
    journald: {at: [500, 140], kind: server, label: "systemd-journald"}
  links:
    - you-sock
    - sock-journald
tables:
  "the new entry":
    columns: [field, value]
    rows: []
simulate:
  - caption: "logger formats a syslog line with a priority value and writes it to the socket /dev/log. A socket is a mailbox one program writes into and another reads from."
    send: [{from: you, to: sock, label: "<13>… change-note: …"}]
  - caption: "journald reads it and splits it into fields. <13> is facility 1 (user) × 8 + priority 5 (notice)."
    send: [{from: sock, to: journald, label: "syslog line"}]
    tables: {"the new entry": {set: [[SYSLOG_IDENTIFIER, change-note], [PRIORITY, "5"], [SYSLOG_FACILITY, "1"], [_TRANSPORT, syslog]]}}
  - caption: "The note is now an entry like any other, stored with the services' lines and found again with journalctl -t change-note."
    ports: {journald:sock: {text: "stored", tone: ok}}
```

**Predict.** With no `-p`, which priority will `logger` use?

**Task 4.** Write a short note with the tag `change-note` at priority `notice` saying what you checked, and read it back:

```bash on:srv1
logger -t change-note -p user.notice "checked ledger batch 4471 and the refunds for C-2291"
journalctl -t change-note -o verbose --no-pager | grep -E 'PRIORITY|SYSLOG_FACILITY|_TRANSPORT|MESSAGE'
```

- `logger -t change-note`: tag the line `change-note`.
- `-p user.notice`: facility `user`, priority `notice`.
- The quoted text is the message.
- `journalctl -t change-note -o verbose`: every field of your note.
- `| grep -E '…'`: keep only the lines naming one of four fields. `-E` lets `|` inside the pattern mean "or".

### What happened

```text
    PRIORITY=5
    _TRANSPORT=syslog
    SYSLOG_FACILITY=1
    MESSAGE=checked ledger batch 4471 and the refunds for C-2291
```

Read the four fields:

- `PRIORITY=5` is `notice`, as you asked.
- `_TRANSPORT=syslog` says the note came in through the syslog socket. The refunds came in as `journal`, and a service's output comes in as `stdout`.
- `SYSLOG_FACILITY=1` is `user`, the facility for ordinary programs.
- `MESSAGE` is your text.

Your note is now an entry like any other, findable with `-t change-note` for as long as the journal keeps it.

Without `-p`, logger(1) uses `user.notice`, so the default was right here. Giving it anyway makes the intent plain. Besides `user`, the facilities `local0` to `local7` are free for your own use (RFC 5424); lab 3 relies on that.

```quiz
question: "Why write a change note into the journal instead of a text file in your home folder?"
choices:
  - text: "It sits in time order next to the events it explains, and anyone who reads the journal finds it"
    correct: true
    why: "journalctl shows it among the service's own lines, with the same clock."
  - text: "The journal never deletes entries"
    why: "It does, by size and age (lab 2)."
  - text: "Entries in the journal can't be read by other administrators"
    why: "Root and the systemd-journal and adm groups read the whole journal."
```

## Summary

- The journal collects service output, syslog messages, its own interface's messages and the kernel's messages in one store, and journalctl reads it back.
- Every option you add to journalctl is a filter, and filters combine with "and". Start with one and add the next. You found one rejected batch with a unit filter and a priority filter together.
- A filter by priority shows the level you name and every more serious one, because a smaller number is more serious.
- You used a time window from one program's report to pick out another program's entries.
- An entry is a set of named fields, and the plain view shows only a few. You counted one customer's refunds by matching a field that the plain view hides.
- Fields that start with an underscore are set by journald and can't be faked. The message text and the tag can say anything.
- You wrote your own note with a tag and a priority, and it is now an entry like any other.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Entry | One message in the journal, stored as a list of names and values | One journal, many writers |
| Trusted field | A field that starts with an underscore, added by journald and not changeable by the program | One journal, many writers |
| Priority | How serious an entry is, from 0 (most serious) to 7 | Priority, in eight steps |
| Identifier (tag) | The name a program gives itself in an entry | Part 1 |
| Time window | The entries between a start time and an end time | A time window |
| Field match | A filter that keeps the entries whose field has a given value | Part 2 |
| Cursor | An entry's exact position in the journal | Part 2 |
| Facility | The part of the system a syslog message comes from | Part 3 |
| Priority value | Facility and priority packed into one number: facility × 8 + priority | Part 3 |

## Verify

```console
labctl check logs-journal-journalctl
```

The **Checks** panel runs the same checks.

## Security lens

- Trusted fields such as `_UID` and `_SYSTEMD_UNIT` can't be faked by a program, which makes the journal good evidence of who did what. The text in `MESSAGE` can say anything: `logger -t sshd "Accepted password for root"` writes a line that looks like sshd's, but its `_COMM` is `logger`.
- Putting someone in `adm` or `systemd-journal` lets them read every service's logs, including anything a service wrongly logs, such as tokens or customer data.
- A program that logs secrets in its messages leaks them to everyone who can read logs. Look for them with `journalctl -g` and a pattern, which searches `MESSAGE`.

## Further consideration

1. `ledger` marks its error with `<3>` on standard output. What would you lose if it wrote everything at `info` and you searched for the word "rejected" instead?
2. Which questions about a server can the journal not answer, because nobody logs that event? How would you find out what a service logs before you need it?

## Reference

- [Debian project history, the 8.x releases](https://www.debian.org/doc/manuals/project-history/detailed.en.html): systemd replaced sysvinit in Debian 8, 25 April 2015 (Introduction)
- [Debian 12 release notes, §5.1.7](https://www.debian.org/releases/bookworm/amd64/release-notes/ch-information.en.html): rsyslog no longer installed by default; read log messages with `journalctl` (Introduction)
- [systemd-journald.service(8)](https://www.freedesktop.org/software/systemd/man/latest/systemd-journald.service.html): what journald collects and from where (Concepts)
- [journalctl(1)](https://www.freedesktop.org/software/systemd/man/latest/journalctl.html): `-u`, `-p` and its ranges, `-t`, `--since`/`--until`, `-n`, `-f`, `--no-pager`, `-o verbose`/`json`, field matches, `-F`, `-g`, `--list-boots`, who may read the journal (Concepts, Parts 1–3)
- [systemd.journal-fields(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd.journal-fields.html): `MESSAGE`, `PRIORITY`, `SYSLOG_IDENTIFIER`, `_TRANSPORT`, `_COMM`, `_BOOT_ID`, `_MACHINE_ID`, trusted fields with `_` (Concepts, Parts 2–3)
- [systemd.exec(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html): `SyslogLevelPrefix=`, a service's output at `info` by default (Concepts)
- [RFC 5424](https://www.rfc-editor.org/rfc/rfc5424.html): the eight severities, the facilities, `local0`–`local7`, the priority value facility × 8 + severity (Concepts, Part 3)
- [logger(1)](https://man7.org/linux/man-pages/man1/logger.1.html): `-t`, `-p`, default `user.notice`, `--journald` (Parts 2–3)
- [systemd-cat(1)](https://www.freedesktop.org/software/systemd/man/latest/systemd-cat.html): a command's output into the journal with a tag and priority (Part 3)
- L. Poettering and K. Sievers, ["Introducing the Journal"](https://docs.google.com/document/d/1IC9yOXj7j6cdLLxWEBAGRL6wl97tFxgjLUEHIX3MSTs/pub), 18 November 2011: one store so that related messages stay together, wall-clock and since-boot times, the cursor, fields so that entries can be indexed (Introduction, Concepts, Parts 1–2)
- [journalctl(1), Debian 13](https://manpages.debian.org/trixie/systemd/journalctl.1.en.html): who may read the system journal and other users' journals (Concepts)
- [sd-daemon(3)](https://manpages.debian.org/trixie/libsystemd-dev/sd-daemon.3.en.html): the priority number in angle brackets, modeled on the kernel's (Concepts)
- [journald.conf(5), Debian 13](https://manpages.debian.org/trixie/systemd/journald.conf.5.en.html): one journal file per login user, because access is given per file (Concepts)
- [systemd, Journal File Format](https://systemd.io/JOURNAL_FILE_FORMAT/): indexes, writing at the end, how damaged files are handled (Concepts)
