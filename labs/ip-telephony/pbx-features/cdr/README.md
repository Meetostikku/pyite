# Call detail records: who called whom, and for how long

## Introduction

**Where we are.** This series, *PBX features*, builds the everyday features of an office phone
system, a PBX (private branch exchange). Its office now has voicemail
(`voip-pbx-features-voicemail`), ring groups (`voip-pbx-features-ring-groups`) and a support queue
(`voip-pbx-features-call-queue`). None of it leaves a trace.

**The problem.** "Did anyone call while I was out?" "How long was that call to the bank?" The PBX
knows, but it doesn't write anything down until you ask it to. A call detail record (CDR) is one
line per call, or per part of a call: who called whom, when, how long, and how it ended.

**Where it came from: CDRs before and after Asterisk 12.** Asterisk's own CDR specification
tells the history. CDRs always tried to give the billing information between two parties, and their
simplicity made billing quick to set up. It was also their biggest weakness once calls got complex:
a call with more than two parties was very hard to track and fold into one or more records. In
Asterisk 12, a new bridging design forced a rewrite. Since then no part of Asterisk edits a CDR
directly, and the behavior between several parties is defined
([Asterisk: CDR Specification](https://docs.asterisk.org/Configuration/Reporting/Call-Detail-Records-CDR/CDR-Specification/)).

**CEL.** Channel Event Logging was added in Asterisk 1.8 (same page).

**Where this lab fits.** It is the last of four labs in the pbx-features series of the Internet
Protocol (IP) telephony module, after `voip-pbx-features-call-queue`. The dial-plans series comes
next, from `voip-dial-plans-e164`.

## Before you start

This lab assumes you know what the office's numbers do when they are called, and how a call that is
answered, canceled or busy ends. These lessons cover that:

- `voip-pbx-features-call-queue`, `-ring-groups` and `-voicemail`: the office phone switch's routes, which this lab
  starts from. A call to 1001–1003 rings for 10 s and then goes to voicemail.
- `voip-call-flow-ringing-and-cancel`: `180 Ringing`, a CANCEL, and `486 Busy Here`.

The commands you'll use most, all on `pbx`:

```text
asterisk -rx "cdr show status"                       whether CDRs are on, and where they go
asterisk -rx "module reload cdr"                     reread cdr.conf after an edit
asterisk -rx "module load cdr_custom.so"             start the backend once cdr_custom.conf exists
asterisk -rx "module reload cdr_custom.so"           reread cdr_custom.conf after a later edit
cat /var/log/asterisk/cdr-custom/Master.csv          every record so far, one line each
```

Task 3 asks you to write a number into a file on `pbx`, under `/root/answers/`.

## Scenario

The office's PBX (private branch exchange) now has voicemail, ring groups and a support queue. Then
the questions start: "Did anyone call while I was out?" "How long was that call to the bank?" "Why
does support say nobody rang?" The PBX knows. It just doesn't write anything down.

In this lab you turn on its **call detail records** (CDRs), one or more lines per call, and make three calls
that end three different ways: answered, busy and unanswered. Then you read what each record says.

| Node | Role | Addresses |
|---|---|---|
| `alice` | desk phone, extension 1001 (pjsua), answers at once (the caller) | `10.0.1.11/24`, gateway `10.0.1.1` |
| `bob` | desk phone, extension 1002 (pjsua), rings until answered | `10.0.2.12/24`, gateway `10.0.2.1` |
| `carol` | desk phone, extension 1003 (pjsua), rings until answered (busy from Task 2 until the end of Task 3) | `10.0.3.13/24`, gateway `10.0.3.1` |
| `r1` | router (FRR) | eth1 `10.0.10.1/24` → pbx; eth2 → alice; eth3 → bob; eth4 → carol |
| `pbx` | Asterisk 22 PBX | `10.0.10.10/24`, gateway `10.0.10.1` |

### What's real here

The PBX is a real Asterisk 22 with its own CDR engine and the `cdr_custom` backend from Alpine Linux's
Asterisk package. Every record is what Asterisk writes. Two things stand in:

- **The phones are programs.** Each phone node runs `pjsua`, a command-line SIP (Session Initiation
  Protocol) phone, driven by the `phone` command. "Answering" is a command, **bob answers** in
  **Tests**.
- **carol's busy signal is a setting.** In Task 2 her phone is set to turn every call away with
  `486 Busy Here`, as if she were always on another call. A person on a real phone would just be
  busy.

## Concepts for this lab

### A call detail record

A **call detail record** (CDR) is one line saying who called whom, when, how long, and how it ended. Phone
companies bill from such records; an office reads them to answer the questions above.

Asterisk's CDR engine writes the records. It hands each finished record to its **backends**, modules
that store it somewhere. This image ships several (`ls /usr/lib/asterisk/modules`):

| Backend | Writes |
|---|---|
| `cdr_csv` | a CSV (comma-separated values) file with a fixed list of columns |
| `cdr_custom` | CSV files whose columns you choose (used here) |
| `cdr_sqlite3_custom` | rows in an SQLite database |
| `cdr_manager` | events on the Asterisk Manager Interface |

`cdr.conf`'s `[general]` section turns the engine on. Its `enable` setting is `yes` by default, and
`no` "will override any loading of backend CDR modules" (Asterisk's cdr.conf documentation). The lab
starts with `enable=no`, and with `cdr_csv` not loaded, so `cdr_custom` is the only backend.

**Why one call can leave several records.** Asterisk builds the records from the state of channels (its
own record of each leg of a call) and bridges (what joins them). A call with more than two parties
is hard to fold into one record. So one call can produce several CDRs, which a billing system has to add
up itself
([Asterisk: CDR Specification](https://docs.asterisk.org/Configuration/Reporting/Call-Detail-Records-CDR/CDR-Specification/)).

The same page names the alternative for when CDRs aren't enough. Channel Event Logging (CEL) records a
sequence of events for each channel instead of a few summary records. It gives far more detail, but you
build the billing logic yourself.

### The fields

Each record describes two sides. **Party A** is the caller's channel and **Party B** the channel it
dialed. From the Asterisk CDR specification, the fields this lab writes:

| Field | Means |
|---|---|
| `uniqueid` | a unique identifier for the Party A channel: the caller's leg |
| `linkedid` | a unique identifier that unites several records of one call |
| `src`, `dst` | the caller's number and the number dialed |
| `dstchannel` | the Party B channel, the leg the PBX dialed (empty if it dialed none) |
| `lastapp` | the last dial-plan application Party A ran: `Dial`, `Echo`, `VoiceMail` |
| `start`, `answer`, `end` | when the record began, was answered (empty if never), and ended |
| `duration` | end minus start, in seconds |
| `billsec` | end minus answer, in seconds: the time actually talking |
| `disposition` | how it ended, from Party A's point of view |

One call can leave **several** records: one per dial attempt, and a new one when a failed `Dial()` is followed by more dial
plan, such as voicemail. They share the `linkedid`.

### Dispositions

The specification's values:

| Disposition | When |
|---|---|
| `ANSWERED` | the channel was answered (after that, the hangup cause no longer changes it) |
| `NO ANSWER` | never answered; the Dial statuses `NOANSWER` and `CANCEL` map here |
| `BUSY` | it dialed, and the other party was busy |
| `FAILED` | it dialed, and the call failed |
| `CONGESTION` | it dialed something congested (cdr.conf's `congestion` setting decides whether it is logged) |

### Choosing the columns: cdr_custom

`cdr_custom` reads `/etc/asterisk/cdr_custom.conf`. In its `[mappings]` section, each line names a
file and gives the text of one line of it, written with dial-plan functions. Asterisk 22's sample
`cdr_custom.conf` calls this a *legacy mapping*:

```text
[mappings]
Master.csv => ${CSV_QUOTE(${CDR(uniqueid)})},${CSV_QUOTE(${CDR(linkedid)})},${CSV_QUOTE(${CDR(src)})},${CSV_QUOTE(${CDR(dst)})},${CSV_QUOTE(${CDR(dstchannel)})},${CSV_QUOTE(${CDR(lastapp)})},${CSV_QUOTE(${CDR(start)})},${CSV_QUOTE(${CDR(answer)})},${CSV_QUOTE(${CDR(end)})},${CSV_QUOTE(${CDR(duration)})},${CSV_QUOTE(${CDR(billsec)})},${CSV_QUOTE(${CDR(disposition)})}
```

| Piece | Means |
|---|---|
| `Master.csv =>` | the file, in `/var/log/asterisk/cdr-custom/` (a name without a leading `/`) |
| `${CDR(uniqueid)}` | the record's `uniqueid` field (the `CDR()` function reads a field) |
| `${CSV_QUOTE(…)}` | puts the value in double quotes, doubling any quote inside it |
| `,` between them | the comma that separates the columns |

So each line holds the twelve fields of the table above, in that order, each in quotes.

Asterisk 22 also has *advanced mappings*: a section named after the file, with `format = dsv` (or
`json`), a separator and quote character, and `fields =` listing the field names without the
dial-plan functions. The sample says a legacy mapping needs an expensive function replacement at
runtime for every record, and an advanced one far less. A legacy mapping like this one,
with commas between the fields and only `CSV_QUOTE` and `CDR`, the module tries to turn into an
advanced mapping itself. This lab keeps the legacy form, because each piece of it reads as what it does.

## Part 1 — Turning the records on

### The idea

Today the engine is off and nothing is written. Two files change that: `cdr.conf` says "log", and
`cdr_custom.conf` says what to write. Then the engine rereads its file, and the backend starts. It isn't
running yet: when Asterisk 22 started, `cdr_custom.conf` didn't exist, so the module declined to load
(the PBX log says `cdr_custom declined to load`). A reload only rereads a module that is running, so
the backend needs `module load` this first time.

**Task 1.** On `pbx`:

1. In `/etc/asterisk/cdr.conf`, change `enable=no` to `enable=yes`.
2. Write the `[mappings]` section from **Concepts** into `/etc/asterisk/cdr_custom.conf` (the file
   doesn't exist yet).

Then reload the engine, load the backend and look at the status:

```bash on:pbx
asterisk -rx "module reload cdr"; asterisk -rx "module load cdr_custom.so"
```

```bash on:pbx
asterisk -rx "cdr show status"
```

### See it

**Predict:** alice calls bob, bob lets it ring for a few seconds and answers, they talk, alice hangs
up. Which two of the twelve fields will differ by the ringing time?

Call bob from alice, run **bob answers** in **Tests** after a few seconds, wait a while, then hang up
on alice (`phone call <number>` dials, `phone hangup` ends the call):

```bash on:alice
phone call 1002
```

```bash on:alice
phone hangup
```

Then read the last record:

```bash on:pbx
tail -n 1 /var/log/asterisk/cdr-custom/Master.csv
```

### What happened

`cdr show status` before Task 1, from a run of this lab:

```text
Call Detail Record (CDR) settings
----------------------------------
  Logging:                    Disabled
  Mode:                       Simple
```

And after it:

```text
Call Detail Record (CDR) settings
----------------------------------
  Logging:                    Enabled
  Mode:                       Simple
  Log calls by default:       Yes
  Log unanswered calls:       No
  Log congestion:             No

  Ignore bridging changes:    No

  Ignore dial state changes:  No

* Registered Backends
  -------------------
    cdr-custom
```

`Logging` went from `Disabled` to `Enabled`, and `cdr-custom` is the one registered backend.
`Log unanswered calls: No` is cdr.conf's `unanswered` setting. It is about calls that are never
answered and never set a Party B, for example a route that only plays a message: those get no record
unless it is `yes` (cdr.conf documentation). A `Dial()` that nobody answers does set a Party B, so it is
recorded anyway, as Part 3 shows.

The first lines in `Master.csv` come from the check's own test call to 600. The PBX places that
call itself, through a `Local` channel, so its `src` is empty. It leaves two records, one for each
half of the `Local` channel:

```text
"1798246186.2","1798246186.2","","600","","Wait","2026-12-26 00:49:46","2026-12-26 00:49:46","2026-12-26 00:49:48","2","2","ANSWERED"
"1798246186.3","1798246186.2","","600","","Echo","2026-12-26 00:49:46","2026-12-26 00:49:46","2026-12-26 00:49:48","2","2","ANSWERED"
```

alice's call to bob, answered after a few rings, from an earlier run of this lab. That run's mapping
had four more columns: `clid` (third), `channel` (sixth), `lastdata` (ninth) and `sequence` (last):

```text
"1798230147.19","1798230147.19","""Alice"" <1001>","1001","1002","PJSIP/1001-00000005","PJSIP/1002-00000006","Dial","PJSIP/1002,10","2026-12-25 20:22:27","2026-12-25 20:22:35","2026-12-25 20:22:46","19","11","ANSWERED","12"
```

`CSV_QUOTE` doubled the quotes around `Alice` in `clid`. The twelve fields this lab maps:

| Field | Value | Read it as |
|---|---|---|
| `uniqueid`, `linkedid` | `1798230147.19` | alice's channel; one record, so the two match |
| `src` → `dst` | `1001` → `1002` | alice called bob |
| `dstchannel` | `PJSIP/1002-00000006` | the leg the PBX dialed to bob's phone |
| `lastapp` | `Dial` | the route's `Dial(PJSIP/1002,10)` |
| `start` / `answer` / `end` | `20:22:27` / `20:22:35` / `20:22:46` | rang 8 s, talked 11 s |
| `duration` | `19` | end minus start: ringing and talking |
| `billsec` | `11` | end minus answer: talking only |
| `disposition` | `ANSWERED` | bob picked up |

```show
title: One answered call, one record
text: Step through alice's call to bob and watch the record fill in.
simplifies: Times are the record's own, to the second; the SIP messages are left out.
tables:
  "Master.csv (the new line)":
    columns: [field, value]
    rows: []
simulate: 
  - caption: "20:22:27: alice dials 1002. The CDR engine opens a record for her channel: start is set, Party B is bob's phone."
    tables: {"Master.csv (the new line)": {set: [["src → dst", "1001 → 1002"], ["start", "20:22:27"]]}}
    send:
      - {path: [alice, r1, pbx], label: INVITE 1002, color: "#1c7ed6"}
      - {path: [pbx, r1, bob], label: INVITE 1002, color: "#1c7ed6", at: 1.2}
  - caption: "20:22:35: bob answers after 8 s of ringing. answer is set."
    tables: {"Master.csv (the new line)": {set: [["answer", "20:22:35"]]}}
    send:
      - {path: [bob, r1, pbx], label: 200 OK, color: "#2b8a3e"}
  - caption: "20:22:46: alice hangs up. The record is finished: duration 19 (end minus start), billsec 11 (end minus answer), ANSWERED. cdr_custom writes the line."
    tables: {"Master.csv (the new line)": {set: [["end", "20:22:46"], ["duration / billsec", "19 / 11"], ["disposition", "ANSWERED"]]}}
    ports: {"pbx:eth1": {text: 1 record written, tone: ok}}
```

```quiz
question: "A call rang for 8 seconds, was answered and lasted 11 more. What are duration and billsec?"
choices:
  - text: "duration 19, billsec 11"
    correct: true
    why: "The CDR specification: duration is end minus start, billsec is end minus answer. The ringing counts only in duration."
  - text: "duration 11, billsec 19"
    why: "billsec starts at the answer, so it can never be longer than duration."
  - text: "Both 19"
    why: "Only a call answered at once, like the echo test, has the two equal."
```

## Part 2 — A busy phone

### The idea

To get a `BUSY` record, someone has to be busy. carol's phone, pjsua, answers incoming calls with the
code in its `--auto-answer` setting. Today that is `180` (ring and wait). With `486` it turns every
call away with `486 Busy Here`: the callee "is currently not willing or able to take additional
calls" (RFC (Request for Comments) 3261 §21.4.24).

The PBX's `Dial()` then returns at once with `DIALSTATUS=BUSY`. The route for 1001–1003 goes on to
`VoiceMail()`, which answers, so alice reaches carol's mailbox.

**Task 2.** On `carol`, in `/etc/pyite/phone.cfg`, change the line `--auto-answer 180` to
`--auto-answer 486`, then restart the phone so it reads the file again:

```bash on:carol
phone restart
```

### What happened

From a run of this lab, a test call to 1003 in the PBX's log after Task 2:

```text
[Dec 26 00:54:03] VERBOSE[1211][C-00000017] pbx.c: Executing [1003@office:2] Dial("Local/1003@office-00000014;2", "PJSIP/1003,10") in new stack
[Dec 26 00:54:03] VERBOSE[1211][C-00000017] pbx.c: Executing [1003@office:3] NoOp("Local/1003@office-00000014;2", "DIALSTATUS=BUSY") in new stack
```

`Dial()` returned `BUSY` straight away, and the next step, `VoiceMail()`, took the call.

```show
title: carol is busy
text: Step through a call to carol after Task 2.
simplifies: The 100 Trying, the ACKs and the voicemail's audio are left out.
simulate:
  - caption: alice calls 1003. The PBX's route runs Dial(PJSIP/1003,10) and sends carol's phone an INVITE.
    send:
      - {path: [alice, r1, pbx], label: INVITE 1003, color: "#1c7ed6"}
      - {path: [pbx, r1, carol], label: INVITE 1003, color: "#1c7ed6", at: 1.2}
  - caption: "carol's phone, with --auto-answer 486, answers 486 Busy Here at once instead of ringing."
    send:
      - path: [carol, r1, pbx]
        label: 486 Busy Here
        color: "#c92a2a"
        pdu: {proto: SIP 486 Busy Here, CSeq: INVITE}
  - caption: Dial() returns with DIALSTATUS=BUSY, and the route goes on to VoiceMail(), which answers alice. One call, two steps, and the CDR engine will write a record for each.
    ports: {"pbx:eth1": {text: DIALSTATUS=BUSY, tone: warn}}
    send:
      - {path: [pbx, r1, alice], label: 200 OK (voicemail), color: "#2b8a3e"}
```

```quiz
question: "After Task 2, why does alice still hear something when she calls carol?"
choices:
  - text: "The route goes on to VoiceMail() after the Dial(), and voicemail answers"
    correct: true
    why: "Dial() returned with BUSY; the dial plan then runs its next step, VoiceMail(1003@office,u), which answers the call."
  - text: "carol's phone answers after the 486"
    why: "486 is a final response: that INVITE is over, and carol's phone never answers it."
  - text: "The PBX tries carol again until she is free"
    why: "Nothing in the route loops; after the Dial() comes voicemail."
```

## Part 3 — Three endings, and one call's records

### The idea

Now one call for each ending, all from alice:

- `600`, the echo test: the PBX answers at once (`Answer()` and `Echo()`), so the call is answered;
- `1003`, carol: busy, then voicemail;
- `1002`, bob: it rings, nobody answers, and alice gives up after 6 seconds (before voicemail would
  pick up at 10).

**Task 3.** Make the three calls from alice, a few seconds each, or run the three matching tests in
**Tests** (**alice calls the echo test (600) for 5 seconds**, **… carol (1003) for 3 seconds**, **… bob
(1002) and gives up after 6 seconds**):

```bash on:alice
phone call 600
```

```bash on:alice
phone call 1003
```

```bash on:alice
phone call 1002
```

Hang up after each with `phone hangup`. Then read alice's records (`grep` keeps the lines whose
`src` is `"1001"`):

```bash on:pbx
grep '"1001",' /var/log/asterisk/cdr-custom/Master.csv
```

Find the busy call's `linkedid` (the second field of a line with `"1003"`), and count every line that
carries it:

```bash on:pbx
grep -c '"<the linkedid>"' /var/log/asterisk/cdr-custom/Master.csv
```

Write that number into `/root/answers/busy-call-records` on `pbx`:

```bash on:pbx
echo <the number> > /root/answers/busy-call-records
```

Last, give carol her phone back: on `carol`, change `--auto-answer 486` back to `--auto-answer 180` in
`/etc/pyite/phone.cfg`, and run `phone restart`. Her phone rings again, and **carol answers** in
**Tests** works as before.

### What happened

From a run of this lab:

```text
"1798246646.128","1798246646.128","1001","600","","Echo","2026-12-26 00:57:26","2026-12-26 00:57:26","2026-12-26 00:57:33","7","7","ANSWERED"
"1798246655.130","1798246655.130","1001","1003","PJSIP/1003-00000019","Dial","2026-12-26 00:57:35","","2026-12-26 00:57:35","0","0","BUSY"
"1798246655.130","1798246655.130","1001","1003","","VoiceMail","2026-12-26 00:57:35","2026-12-26 00:57:35","2026-12-26 00:57:40","4","4","ANSWERED"
"1798246662.134","1798246662.134","1001","1002","PJSIP/1002-0000001b","Dial","2026-12-26 00:57:42","","2026-12-26 00:57:50","8","0","NO ANSWER"
```

| Call | Records | Read them as |
|---|---|---|
| to `600` | `Echo`, 7 s, billsec 7, `ANSWERED` | the PBX answered at once, so duration and billsec are equal; no `dstchannel`, because nothing was dialed |
| to `1003` | `Dial` to `PJSIP/1003-00000019`, 0 s, `BUSY`; then `VoiceMail`, 4 s, billsec 4, `ANSWERED` | carol's 486 ended the Dial within the second, and voicemail answered. Both lines carry `1798246655.130` |
| to `1002` | `Dial` to `PJSIP/1002-0000001b`, 8 s, billsec 0, `NO ANSWER`, no `answer` time | bob's phone rang until alice's hangup reached the PBX, 8 s after the call began in this run |

The count for the busy call's linkedid, from the same run:

```text
linkedid 1798246655.130
2
```

Two records, one call. alice's call to bob in Part 1 of that run left two as well, because nobody
answered in time: a `Dial` with `NO ANSWER` after the 10 s timeout, and a `VoiceMail` with `ANSWERED`.

```show
title: Three calls, four records
text: Step through alice's three calls and the records the PBX writes.
simplifies: Only the record fields are shown; the SIP messages are left out.
tables:
  "Master.csv (alice's calls)":
    columns: [dst, lastapp, duration, billsec, disposition]
    rows: []
simulate: 
  - caption: "alice calls the echo test, 600. The PBX answers at once, so duration and billsec are equal. ANSWERED."
    tables: {"Master.csv (alice's calls)": {set: [["600", "Echo", "7", "7", "ANSWERED"]]}}
    ports: {"pbx:eth1": {text: ANSWERED, tone: ok}}
  - caption: "alice calls carol, 1003. The Dial gets 486: one record, BUSY. Voicemail then answers: a second record with the same linkedid, ANSWERED."
    tables: {"Master.csv (alice's calls)": {set: [["1003", "Dial", "0", "0", "BUSY"], ["1003 ", "VoiceMail", "4", "4", "ANSWERED"]]}}
    ports: {"pbx:eth1": {text: BUSY then voicemail, tone: warn}}
  - caption: "alice calls bob, 1002. bob's phone rings and she hangs up; the record says 8 s. The Dial was canceled: NO ANSWER, billsec 0."
    tables: {"Master.csv (alice's calls)": {set: [["1002", "Dial", "8", "0", "NO ANSWER"]]}}
    ports: {"pbx:eth1": {text: NO ANSWER, tone: bad}}
```

```quiz
question: "A manager asks how many calls to carol were answered today. Why is counting `ANSWERED` lines with `\"1003\"` wrong?"
choices:
  - text: "Voicemail's record is ANSWERED too, though carol never picked up"
    correct: true
    why: "The busy call left a Dial record (BUSY) and a VoiceMail record (ANSWERED) with the same linkedid. Count the Dial records, or group by linkedid."
  - text: "BUSY calls are recorded as ANSWERED"
    why: "The Dial record says BUSY; it is the later voicemail record that says ANSWERED."
  - text: "Answered calls aren't recorded unless unanswered=yes"
    why: "unanswered is about calls that are never answered and have no Party B; answered calls are always recorded."
```

```quiz
question: "bob rang for 6 seconds and alice hung up. Which disposition, and why that one?"
choices:
  - text: "NO ANSWER: alice's hangup canceled the Dial, and CANCEL maps to NO ANSWER"
    correct: true
    why: "The CDR specification maps the Dial statuses NOANSWER and CANCEL to NO ANSWER."
  - text: "FAILED: the call didn't connect"
    why: "FAILED is for a dial attempt that failed, such as no route; bob's phone rang normally."
  - text: "BUSY: bob didn't answer"
    why: "BUSY needs the far end to say it is busy (486); bob's phone said 180 Ringing."
```

### Going further: channel events (CEL)

A CDR is a summary: one line per call leg, written at the end. Asterisk also has **Channel Event
Logging** (CEL), which writes one line per *event*: a channel created (`CHANNEL_START`), answered
(`ANSWER`), entering and leaving a bridge (`BRIDGE_ENTER`, `BRIDGE_EXIT`), hung up (`HANGUP`), and
`LINKEDID_END` when the last channel of a linkedid is gone. The CEL specification says its records
"provide substantially more information than CDRs", for building a billing system of your own.

This PBX has the CEL engine and a `cel_custom` backend, but no `cel.conf`, so
`asterisk -rx "cel show status"` prints `CEL Logging: Disabled`. This lab leaves it off.

## Summary

- A call detail record says who called whom, when, for how long and how the call ended.
- Asterisk's CDR engine hands each finished record to a backend. You turned the engine on, and one backend wrote the records to a CSV file with columns the lab chose.
- Duration runs from the start of the record to its end. Billsec runs from the answer to the end, so ringing time is not in it.
- The disposition says how the record ended, as Party A saw it: answered, no answer, busy, failed or congestion.
- One call can leave several records. The busy call left one for the attempt to ring carol and one for voicemail, joined by the same linkedid.
- To count answered calls, look at the records of the ringing attempts or group by linkedid, because voicemail's record says answered too.
- The records show who talks to whom, so the file needs protection, and a copy kept elsewhere if it is evidence.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Call detail record (CDR) | One line that says who called whom, when, how long and how it ended | A call detail record |
| Backend | A module that stores finished records somewhere | A call detail record |
| Channel Event Logging (CEL) | A log of events for each channel, more detailed than CDRs | A call detail record |
| Party A | The caller's channel | The fields |
| Party B | The channel that Party A dialed | The fields |
| Uniqueid | The identifier of the Party A channel | The fields |
| Linkedid | The identifier that unites several records of one call | The fields; Part 3 |
| Duration | End minus start, in seconds | The fields |
| Billsec | End minus answer, in seconds: the time spent talking | The fields |
| Disposition | How a record ended, from Party A's point of view | Dispositions |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-pbx-features-cdr
```

## Security lens

- **The records are a map of who talks to whom.** Each line names the caller, the number and the
  time. `ls -l /var/log/asterisk/cdr-custom/` shows who can read them; keep the directory to the
  `asterisk` user and whoever audits calls.
- **They catch fraud after the fact.** Toll fraud shows up as answered calls to numbers nobody in the
  office calls, often at night. `grep '"ANSWERED"' /var/log/asterisk/cdr-custom/Master.csv` and a look at
  `dst` and `start` is the first check.
- **A record can be edited.** A CSV file on the PBX is easy to change for anyone with root. Send the
  records somewhere else as well (another backend, or a log server) if they are evidence.

## Further consideration

1. The busy call left two records. How would you report "one call, ended busy, went to voicemail" from
   them, using `linkedid` and the record order?
2. `billsec` is in whole seconds. A carrier bills per started minute. What does cdr.conf's
   `initiatedseconds` change, and would it matter for that?

## Reference

- [Asterisk documentation: CDR Specification](https://docs.asterisk.org/Configuration/Reporting/Call-Detail-Records-CDR/CDR-Specification/): the fields, Party A and B, dispositions, when one call leaves several records (Concepts, Parts 1–3); the overview: why CDRs struggled with multi-party calls, the Asterisk 12 rewrite, CEL from Asterisk 1.8 (Introduction)
- [Asterisk documentation: cdr.conf](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/cdr/): `enable`, `unanswered`, `congestion`, `initiatedseconds` (Concepts, Part 1, Further consideration)
- [Asterisk 22.11.0 sample cdr_custom.conf](https://github.com/asterisk/asterisk/blob/22.11.0/configs/samples/cdr_custom.conf.sample): legacy `[mappings]` with `CDR()` and `CSV_QUOTE()`, advanced mappings with `fields =`, the cdr-custom directory (Concepts)
- [Asterisk documentation: Channel Event Logging (CEL)](https://docs.asterisk.org/Configuration/Reporting/Channel-Event-Logging-CEL/) and [CEL Specification](https://docs.asterisk.org/Configuration/Reporting/Channel-Event-Logging-CEL/CEL-Specification/): the events, and CEL compared with CDRs (Going further)
- [RFC 3261 §21.4.24](https://www.rfc-editor.org/rfc/rfc3261.html#section-21.4.24): `486 Busy Here` (Part 2)
