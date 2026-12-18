# Reading the journal with journalctl

## Before you start

- `logs-primer`: what the journal is, priorities and facilities.
- `systemd-units-services`: services and `systemctl status`.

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

journald takes in four kinds of message (systemd-journald.service(8)):

- what services print on their standard output and standard error;
- messages sent through the older syslog interface, by the `logger` command or by a program calling the C library's syslog(3) function;
- messages sent with journald's own interface;
- the kernel's messages.

A name with a number in brackets, such as journalctl(1), is a manual page and its section; each one used here is linked under Reference.

**An entry is a set of fields.** Each entry is a list of `NAME=value` pairs. `MESSAGE` holds the text you normally read. journald adds fields of its own, which start with an underscore: `_PID` (the process number), `_UID` (the user), `_SYSTEMD_UNIT` (the service) and `_HOSTNAME`. systemd.journal-fields(7) calls these **trusted fields**, because a program can't fake them. A program may also add fields of its own. On `srv1`, `refunds` adds `CUSTOMER=`.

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

### Who may read it

Each user may read their own entries. The whole system journal is readable by root and by members of the groups `systemd-journal`, `adm` and `wheel` (journalctl(1)). An administrator who needs logs but not root can be put in one of those groups. In this lab you are root.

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

The card shows two of these filters narrowing the journal down, one at a time.

```show
title: "Two filters, one answer"
text: "Step through how -p and -u narrow the journal down to ledger's errors."
simplifies: "The journal holds a few thousand entries here; four stand for them all."
stage:
  nodes:
    ledger: {at: [60, 60], icon: "⚙", label: "ledger.service"}
    mailer: {at: [60, 220], icon: "⚙", label: "mailer.service"}
    journald: {at: [280, 140], kind: server, label: "systemd-journald"}
    you: {at: [500, 140], icon: "⌨", label: "journalctl"}
  links:
    - ledger-journald
    - mailer-journald
    - journald-you
tables:
  "what you see":
    columns: [unit, priority, message]
    rows:
      - [ledger, info, "batch 4470 posted"]
      - [ledger, err, "batch 4471 rejected…"]
      - [mailer, info, "queue run: 0 messages waiting"]
      - [mailer, err, "relay … refused the connection"]
simulate:
  - caption: "Both services log all day, mostly at info. journalctl alone shows every line."
    send: [{from: ledger, to: journald, label: "info"}, {from: mailer, to: journald, label: "info", at: 0.3}, {from: journald, to: you, label: "everything", at: 0.6}]
  - caption: "-p err keeps priority err and worse. Two errors are left, from two services."
    tables: {"what you see": {set: [[ledger, err, "batch 4471 rejected…"], [mailer, err, "relay … refused the connection"]]}}
  - caption: "Adding -u ledger.service keeps only ledger's: one line, the answer."
    tables: {"what you see": {set: [[ledger, err, "batch 4471 rejected…"]]}}
    send: [{from: journald, to: you, label: "1 entry", color: "#2b8a3e"}]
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

To narrow by time, add `--since` and `--until`. They take times such as `"2026-12-15 09:00"`, words such as `today` and `yesterday`, or relative times like `"-10min"`. So `journalctl -u ledger.service --since "-10s"` shows just the last ten seconds.

When you're watching a problem happen, `journalctl -u ledger.service -f` prints each new line as it arrives. It keeps running until you press Ctrl-C.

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
text: "Step through what refunds sends, what journald adds, and how a field match finds entries."
simplifies: "journald's indexes are drawn as a table; it adds a few more trusted fields than shown."
stage:
  nodes:
    refunds: {at: [60, 140], icon: "⚙", label: "refunds"}
    journald: {at: [300, 140], kind: server, label: "systemd-journald"}
    you: {at: [520, 140], icon: "⌨", label: "journalctl"}
  links:
    - refunds-journald
    - journald-you
tables:
  "one entry":
    columns: [field, value, set by]
    rows:
      - [MESSAGE, "refund issued", refunds]
      - [CUSTOMER, "C-2291", refunds]
      - [PRIORITY, "5", refunds]
simulate:
  - caption: "refunds sends three fields of its own: the text, the customer and the priority."
    send: [{from: refunds, to: journald, label: "MESSAGE CUSTOMER PRIORITY"}]
  - caption: "journald adds trusted fields it knows for itself: the process, its user, the host. They start with _."
    tables: {"one entry": {set: [[MESSAGE, "refund issued", refunds], [CUSTOMER, "C-2291", refunds], [PRIORITY, "5", refunds], [_PID, "178", journald], [_UID, "0", journald], [_HOSTNAME, "srv1", journald]]}}
  - caption: "A match such as CUSTOMER=C-2291 returns only the entries that have that field with that value. Entries for other customers, and entries with no CUSTOMER field at all, are left out."
    send: [{from: journald, to: you, label: "matching entries", color: "#2b8a3e"}]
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

**Predict.** How will you count the refunds for C-2291 without reading every entry's fields by hand?

**Task 2.** Write the number of refunds issued to customer C-2291 into `/root/answers/c2291-refunds`:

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

**Task 3.** Write a short note with the tag `change-note` at priority `notice` saying what you checked, and read it back:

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

- [systemd-journald.service(8)](https://www.freedesktop.org/software/systemd/man/latest/systemd-journald.service.html): what journald collects and from where (Concepts)
- [journalctl(1)](https://www.freedesktop.org/software/systemd/man/latest/journalctl.html): `-u`, `-p` and its ranges, `-t`, `--since`/`--until`, `-n`, `-f`, `--no-pager`, `-o verbose`/`json`, field matches, `-F`, `-g`, `--list-boots`, who may read the journal (Concepts, Parts 1–3)
- [systemd.journal-fields(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd.journal-fields.html): `MESSAGE`, `PRIORITY`, `SYSLOG_IDENTIFIER`, `_TRANSPORT`, `_COMM`, `_BOOT_ID`, `_MACHINE_ID`, trusted fields with `_` (Concepts, Parts 2–3)
- [systemd.exec(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html): `SyslogLevelPrefix=`, a service's output at `info` by default (Concepts)
- [RFC 5424](https://www.rfc-editor.org/rfc/rfc5424): the eight severities, the facilities, `local0`–`local7`, the priority value facility × 8 + severity (Concepts, Part 3)
- [logger(1)](https://man7.org/linux/man-pages/man1/logger.1.html): `-t`, `-p`, default `user.notice`, `--journald` (Parts 2–3)
- [systemd-cat(1)](https://www.freedesktop.org/software/systemd/man/latest/systemd-cat.html): a command's output into the journal with a tag and priority (Part 3)
