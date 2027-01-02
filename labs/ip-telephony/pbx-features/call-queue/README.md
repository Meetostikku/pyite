# A call queue with music on hold

## Introduction

**Where we are.** This series, *PBX features*, builds the everyday features of an office phone
system, a PBX (private branch exchange). `voip-pbx-features-voicemail` answered for people who were
away, and `voip-pbx-features-ring-groups` made one number ring several phones. A ring group forgets
each caller the moment its phones stop ringing.

**The problem.** On a busy line, callers hear endless ringing or give up, and phones already on a
call are rung anyway. A call queue holds the caller instead of the phones: it answers, plays music,
and offers the call to each agent as one becomes free.

**Where it came from.** Queues come from telephone traffic engineering, which has one formula for
a system that turns callers away and another for a system that makes them wait. The Concepts
section explains the two, Erlang B and Erlang C, and what they mean for a queue.

**Where this lab fits.** It is the third of four labs in the pbx-features series of the Internet
Protocol (IP) telephony module, after `voip-pbx-features-ring-groups` and before
`voip-pbx-features-cdr`.

## Before you start

This lab assumes you know how an office phone system rings several phones, together or in turn, and that
it can play music to a waiting caller. These lessons cover that:

- `voip-pbx-features-ring-groups`: ring groups and hunt groups, which a queue improves on.
- `voip-call-flow-hold`: music on hold for a held call.

## Scenario

The sales line rings everyone and the support line hunts in a fixed order. But on a busy morning,
callers to support hear endless ringing or give up. The office wants a real support queue on
**3000**: a caller waits, hearing music, until bob or carol is free, and the two take calls in
turn.

You'll work on the office's phone switch, an Asterisk PBX (private branch exchange), in three steps:
give it some music, build the queue, then change how it picks who answers.

| Node | Role | Addresses |
|---|---|---|
| `alice` | desk phone, extension 1001, answers at once (the caller) | `10.0.1.11/24`, gateway `10.0.1.1` |
| `bob` | desk phone, extension 1002, rings until answered (an agent) | `10.0.2.12/24`, gateway `10.0.2.1` |
| `carol` | desk phone, extension 1003, rings until answered (an agent) | `10.0.3.13/24`, gateway `10.0.3.1` |
| `r1` | router (FRR) | eth1 `10.0.10.1/24` → pbx; eth2 → alice; eth3 → bob; eth4 → carol |
| `pbx` | Asterisk 22 PBX | `10.0.10.10/24`, gateway `10.0.10.1` |

To pick up a ringing call, run **bob answers** or **carol answers** from **Tests**.

### What's real here

The PBX is real Asterisk 22 with its real queue and music-on-hold modules, and the music is
Asterisk's own sample recordings. Every message and audio packet you capture really crossed the
links. Two things stand in for the real world:

- **The phones are programs, not handsets.** Each phone node runs `pjsua`, a command-line Session
  Initiation Protocol (SIP) phone. It has no speaker, so nobody actually *hears* the music. You see
  it instead, as audio packets in the capture and as lines in the PBX's log.
- **You are the agent.** bob's and carol's phones ring until you run **bob answers** or **carol
  answers**. In a real call center a person would decide.

The `show` cards in each Part animate the same exchanges; each card says what it leaves out.

## Concepts for this lab

The reading `voip-reading-pbx-trunks-and-numbering` explains PBXs and dial plans in more depth.
Here is what this lab uses.

### A queue holds callers, not phones

A ring group or a hunt group has no memory. Every call starts the same list again. It rings phones
that are already on a call. And it gives up when its timeouts run out.

A **call queue** works like the queue at a bank counter. The caller is let in and waits in line.
Each time a clerk is free, the next person in line goes to them.

In PBX terms, the queue holds the *caller*. It answers the call, plays music, and keeps offering
the call to free **members** until one answers or the caller's own time limit runs out. A member is
an agent's phone; here, bob's and carol's.

**Two designs, two formulas.** Telephone traffic engineering has a formula for each design. The
Erlang B formula assumes there is no queue: when every line is
busy, a new call is blocked and lost, and the formula gives the chance of that. The Erlang C
formula assumes a queue, and gives the chance that a new call has to wait because every server is in
use ([Technion, Erlang B/C/A in the QED Regime](https://serveng.technion.ac.il/files/Lectures/ErlangABC.pdf),
which lists B as P(Blocked) for M/M/N/N and C as P(Wait > 0) for M/M/N).

The next comparison is this lab's own reasoning, not a sourced claim. A ring group behaves like the first model: a caller who
finds every phone busy is simply not connected. A queue behaves like the second. It turns a lost
call into a wait, so the question you ask of it changes from "how many callers are turned away?" to
"how long do they wait?".

Asterisk's queue module, `app_queue`, does this. The queues are defined in
`/etc/asterisk/queues.conf`, and the dial plan sends a call into one with the `Queue()` application
([Asterisk docs: Queue](https://docs.asterisk.org/Latest_API/API_Documentation/Dialplan_Applications/Queue/)).

### Ring strategy

How the queue picks an agent is its **strategy** (from the Asterisk 22 sample `queues.conf`):

| Strategy | Who rings |
|---|---|
| `ringall` | every available member, until one answers (the default) |
| `rrmemory` | one member at a time, round robin, remembering where the last call left off |
| `linear` | one at a time, always in the order of the file |
| `leastrecent`, `fewestcalls`, `random` | the member who hung up longest ago, who took fewest calls, or a random one |

"Round robin" means taking turns in a fixed circle: bob, carol, bob, carol. Two timers shape every
strategy:

- `timeout`: how long one member rings before the queue gives up on them for now;
- `retry`: the pause before the queue tries again.

The sample file describes one more timer that matters in a real call center, wrap-up time: how long
the queue waits after a successful call before it sends that member another one. Its default is 0,
no delay ([Asterisk 22 sample queues.conf](https://github.com/asterisk/asterisk/blob/22/configs/samples/queues.conf.sample)).
This lab's own reasoning, not a sourced claim: without it, an agent who has just hung up can be rung again at once.

### Music on hold

**Music on hold** is sound the PBX plays to a caller who is waiting. Asterisk's music-on-hold
module, `res_musiconhold`, plays it from **classes**. A class is a named source of music, defined
in `/etc/asterisk/musiconhold.conf`.

With `mode=files`, a class plays the sound files in its directory, one after another. The PBX sends
them to the caller like any other call audio: as RTP (Real-time Transport Protocol) packets, encoded
in the call's codec. A codec is the way sound is turned into bytes. This lab's calls use PCMU (PCM
mu-law), the G.711 codec; PCM is pulse code modulation.

With no class, there is nothing to play. The starting configs have an empty `musiconhold.conf`, and
`moh show classes` lists nothing.

## Part 1 — Something to listen to

### The idea

A queue keeps a caller waiting, so it needs something to play. The PBX's container image ships five
recordings in `/var/lib/asterisk/moh`, from Asterisk's own `asterisk-sounds-moh` package. You'll
make a class named `default` that points at that directory; the queue in Part 2 will use it.

```show
title: A waiting caller hears the PBX
text: Step through what music on hold is on the wire.
simplifies: One RTP packet stands for a stream of 50 a second (one every 20 ms). The queue and the agents are left out.
start:
  ports: {"pbx:eth1": {text: no MOH class, tone: muted}}
simulate:
  - caption: alice's call waits at the PBX. With no music-on-hold (MOH) class, the PBX has nothing to send her, so the line is silent.
    send:
      - {path: [alice, r1, pbx], label: INVITE 3000, color: "#1c7ed6"}
  - caption: "With a class, the PBX reads the next file in its directory and sends it to alice as RTP (Real-time Transport Protocol), encoded in the call's codec: payload type 0 is PCMU, and each packet carries 172 bytes of UDP payload. The outcome: the waiting caller hears music, and her phone needs nothing special to play it. Task 1 creates this class."
    ports: {"pbx:eth1": {text: class default, tone: ok}}
    send:
      - {path: [pbx, r1, alice], label: RTP music, color: "#c2255c", pdu: {proto: RTP, payload type: 0 PCMU, UDP payload: 172 bytes}}
```

### See it

```bash on:pbx
asterisk -rx "moh show classes"
ls /var/lib/asterisk/moh
```

`asterisk -rx "<command>"` runs one Asterisk command and prints its answer. `moh show classes`
lists the music-on-hold classes Asterisk knows. `ls` lists the files in the music directory.

The first prints nothing: no class exists yet. The second lists the five `.wav` files.

**Predict:** the music is in files on the PBX's disk, but alice's call carries G.711 PCMU. Who
converts the music, and when?

**Task 1.** Create the `default` class:

```bash on:pbx
cat > /etc/asterisk/musiconhold.conf <<'CONF'
[default]
mode=files
directory=moh
CONF
asterisk -rx "moh reload"
asterisk -rx "moh show classes"
asterisk -rx "moh show files"
```

| Piece | Meaning |
|---|---|
| `cat > … <<'CONF'` … `CONF` | replace `musiconhold.conf` with the lines in between |
| `[default]` | a class named `default`, the name the queue will ask for |
| `mode=files` | play sound files from a directory, one after another |
| `directory=moh` | which directory: `moh`, a relative path (What happened shows where it points) |
| `moh reload` | make the running Asterisk read `musiconhold.conf` again |
| `moh show classes`, `moh show files` | list the classes, then the files each class will play |

### What happened

```text
Class: default
	Mode: files
	Directory: moh
Class: default
	File: /var/lib/asterisk/moh/macroform-cold_day
	File: /var/lib/asterisk/moh/manolo_camp-morning_coffee
	File: /var/lib/asterisk/moh/macroform-robot_dity
	File: /var/lib/asterisk/moh/reno_project-system
	File: /var/lib/asterisk/moh/macroform-the_simplicity
```

The first block is `moh show classes`: one class, `default`, in `files` mode, reading directory
`moh`. The second is `moh show files`: the five recordings that class will play in turn.

Two things to notice in the file paths:

- **Where `moh` points.** A relative `directory=moh` is read under Asterisk's data directory,
  `/var/lib/asterisk`. So the class plays `/var/lib/asterisk/moh`, the folder you listed earlier.
- **No file extensions.** The files are listed without `.wav`. That's the answer to the Predict:
  Asterisk picks the best format it has for the call and converts it to the call's codec, PCMU, as
  it plays. The PBX does the converting, while the music runs; the caller's phone only receives
  ordinary call audio.

```quiz
question: "The queue plays the default class to alice. Where does the sound alice hears come from?"
choices:
  - text: "A file on the PBX, which Asterisk encodes and sends to alice as RTP"
    correct: true
    why: "mode=files plays the files in /var/lib/asterisk/moh; the PBX sends them in the call's codec, like any other audio."
  - text: "alice's phone plays its own music while it waits"
    why: "alice's phone is in an answered call and only plays what the PBX sends it. Her phone has no idea she is in a queue."
  - text: "One of the agents' phones"
    why: "No agent has answered yet. The music is the PBX's own audio on alice's leg."
```

## Part 2 — The support queue

### The idea

You'll build a queue named `support` with bob and carol as its members, playing the `default` class.
Number 3000 does two things in order:

1. It answers the call with `Answer()`. `Queue()` doesn't answer a call on its own, and music can
   only flow on an answered call.
2. It puts the caller in the queue for up to 60 seconds.

The queue starts with the `ringall` strategy: it rings every free member at once, like the ring
group. The differences are what the caller gets: music instead of ringing, and a queue that tries
again after `retry` seconds instead of giving up.

```show
title: alice waits in the queue
text: Step through a call to 3000 with the ringall strategy, answered by carol.
simplifies: The INVITEs' digest challenge and the provisional responses are left out.
tables:
  "queue show support":
    columns: [member, state]
    rows: [[Bob (PJSIP/1002), Not in use], [Carol (PJSIP/1003), Not in use]]
simulate:
  - caption: "alice dials 3000. The PBX answers at once (Answer(), the 200 OK), then Queue() puts her in the support queue and starts the music. The table is what queue show support would list: both members are free (Not in use)."
    send:
      - {path: [alice, r1, pbx], label: INVITE 3000, color: "#1c7ed6"}
      - {path: [pbx, r1, alice], label: 200 OK, color: "#2b8a3e", at: 0.9}
      - {path: [pbx, r1, alice], label: RTP music, color: "#c2255c", at: 1.8}
  - caption: With ringall, the queue calls both free members at once, and both show Ringing. alice keeps hearing music, not ringing.
    send:
      - {path: [pbx, r1, bob], label: INVITE, color: "#1c7ed6"}
      - {path: [pbx, r1, carol], label: INVITE, color: "#1c7ed6"}
    tables: {"queue show support": {set: [[Bob (PJSIP/1002), Ringing], [Carol (PJSIP/1003), Ringing]]}}
  - caption: "carol answers. The queue stops the music, cancels bob's INVITE and bridges carol to alice. The outcome: alice talks to carol, carol is In use, and bob is free (Not in use) for the next caller."
    send:
      - {path: [carol, r1, pbx], label: 200 OK, color: "#2b8a3e"}
      - {path: [pbx, r1, bob], label: CANCEL, color: "#c92a2a", at: 0.9}
    tables: {"queue show support": {set: [[Bob (PJSIP/1002), Not in use], [Carol (PJSIP/1003), In use]]}}
```

**Task 2.** Create the queue and send 3000 to it:

```bash on:pbx
cat > /etc/asterisk/queues.conf <<'CONF'
[general]

[support]
strategy=ringall
musicclass=default
timeout=8
retry=2
ringinuse=no
member => PJSIP/1002,0,Bob
member => PJSIP/1003,0,Carol
CONF
cat >> /etc/asterisk/extensions.conf <<'CONF'

; 3000: the support queue; a caller waits there for up to 60 s
exten => 3000,1,Answer()
 same => n,Queue(support,,,,60)
 same => n,Hangup()
CONF
asterisk -rx "module reload app_queue.so"
asterisk -rx "dialplan reload"
asterisk -rx "queue show support"
```

```vendors
ios-xe:
  cmd: |
    ! Cisco Unified CME: a plain hunt group gives a waiting caller ringback or busy, not a
    ! queue; queuing with music on hold is the B-ACD (Basic Automatic Call Distribution)
    ! Tcl application in front of a hunt group (now end of sale). No same-meaning setting
    ! for ringinuse=no: CME's per-line call waiting and huntstop decide that.
    application
     service queue flash:app-b-acd-2.1.0.0.tcl
      param queue-len 15
    voice hunt-group 1 longest-idle
     pilot 3333
     list 3001,3004
     timeout 10
  doc: https://cisco.com/en/US/docs/voice_ip_comm/cucme/bacd/configuration/guide/40bacd.html
```

What each line does:

| Line | Meaning |
|---|---|
| `[general]` | global queue settings; left empty, but `app_queue` won't load without it |
| `[support]` | a queue named `support` |
| `strategy=ringall` | ring every free member at once (Part 3 changes this) |
| `musicclass=default` | play the class from Task 1 to waiting callers |
| `timeout=8` | ring a member for 8 seconds per try |
| `retry=2` | wait 2 seconds before the next try |
| `ringinuse=no` | skip a member who is already on a call |
| `member => PJSIP/1002,0,Bob` | a member: `interface,penalty,name`. The interface is bob's phone; penalty `0` puts both members on an equal footing; `Bob` is the name `queue show` prints |
| `exten => 3000,1,Answer()` | number 3000, step 1: answer the call |
| ` same => n,Queue(support,,,,60)` | step 2: join queue `support`. The empty arguments are options this lab doesn't use; the fifth, `60`, is how many seconds the caller may wait |
| ` same => n,Hangup()` | step 3: hang up once `Queue()` returns, for example after 60 s |
| `module reload app_queue.so` | make the queue module read `queues.conf` again |
| `dialplan reload` | make Asterisk read `extensions.conf` again |
| `queue show support` | print the queue: strategy, counters, members, waiting callers |

`cat >` replaces `queues.conf`, while `cat >>` adds to the end of `extensions.conf`, where the
`[office]` context is.

### See it

Capture on the `alice`–`r1` link with the **Voice** preset, run **alice calls the support queue
(3000)**, and don't answer yet. While the agents ring, run **The support queue**:

```show
title: Waiting with music, live
text: Press ▶ Live, then call 3000 from alice. The PBX answers at once, and music runs to alice until an agent answers.
live:
  link: alice:eth1
  filter: Voice
  match: INVITE|200|BYE|PCMU|RTP
```

**Predict:** the PBX answers alice before any agent does. In the capture, what will you see on
alice's link between that `200 OK` and the moment an agent answers? Which address will it come
from, and how often?

### What happened

`queue show support`, measured with alice waiting 4 seconds:

```text
support has 1 calls (max unlimited) in 'ringall' strategy (0s holdtime, 0s talktime), W:0, C:0, A:0, SL:0.0%, SL2:0.0% within 0s
   Members:
      Bob (PJSIP/1002) (ringinuse enabled) (Ringing) has taken no calls yet
      Carol (PJSIP/1003) (ringinuse enabled) (Ringing) has taken no calls yet
   Callers:
      1. PJSIP/1001-00000009 (wait: 0:04, prio: 0)
```

(That run was before `ringinuse=no` was added; yours says `ringinuse disabled`.) Read it top down:

- **First line:** the queue `support` has 1 caller waiting, no limit on how many (`max
  unlimited`), and uses `ringall`. `C:0` counts completed calls and `A:0` abandoned ones (both
  explained below). The other counters aren't used in this lab.
- **Members:** bob and carol, each with the name from their `member =>` line, both `Ringing`, and
  neither has taken a call yet.
- **Callers:** one waiting caller, number `1` in line: alice's channel `PJSIP/1001-…`, waiting 4
  seconds so far.

Now the capture, which answers the Predict. alice's call was answered at once, by the PBX: the `200
OK` comes straight after the INVITE. Then RTP flows from the PBX, `10.0.10.10`, to alice: 172-byte
UDP (User Datagram Protocol) payloads every 20 ms, which is the music in PCMU. That's 50 packets a
second, while the agents' phones ring.

The PBX's log tells the same story with times:

```text
[03:48:13] Executing [3000@office:2] Queue("PJSIP/1001-00000009", "support,,,,60")
[03:48:13] res_musiconhold.c: Started music on hold, class 'default', on channel 'PJSIP/1001-00000009'
[03:48:13] app_queue.c: Called PJSIP/1003
[03:48:13] app_queue.c: Called PJSIP/1002
[03:48:20] app_queue.c: PJSIP/1003-0000000a answered PJSIP/1001-00000009
[03:48:20] res_musiconhold.c: Stopped music on hold on PJSIP/1001-00000009
```

At 03:48:13, step 2 of 3000 ran `Queue()`, the music started on alice's channel, and the queue
called both phones in the same second. At 03:48:20, carol answered. That's 7 seconds in, inside
the 8-second `timeout`. The queue then stopped the music and bridged her to alice.

After the call, `queue show support` counts it: `C:1` (one completed call) and a holdtime of 7 s,
the time alice waited. A caller who hangs up while waiting counts under `A` (abandoned). These are
the numbers a call-center supervisor watches.

`ringinuse=no` matters as soon as there are several callers. Measured with bob on a call to alice:
`queue show` listed him `(ringinuse disabled) (In use)`. A new queue call rang only carol: twice,
8 seconds each (`timeout`) with 2 seconds between (`retry`).

```quiz
question: "alice has waited 30 seconds in the queue and nobody has answered. What does her phone show?"
choices:
  - text: "A connected call: the PBX answered at once and has been playing her music"
    correct: true
    why: "3000 runs Answer() before Queue(), so alice's call is up from the start; she is talking to the PBX."
  - text: "Still ringing"
    why: "That's a ring group or hunt group: Dial() passes ringing back. A queue that answers plays music instead."
  - text: "The call failed after the 8-second timeout"
    why: "timeout is how long one member rings. The caller stays in the queue for up to the 60 s given to Queue()."
```

```quiz
question: "bob is on a call when a second caller joins the queue. With `ringinuse=no`, what happens?"
choices:
  - text: "Only carol rings; bob is skipped while he is in use"
    correct: true
    why: "The queue reads each member's device state; ringinuse=no leaves out members who are In use, as measured here."
  - text: "bob's phone rings too, as call waiting"
    why: "That's ringinuse=yes, the default, which the first queue show listed as 'ringinuse enabled'."
  - text: "The caller is refused until both are free"
    why: "The queue keeps the caller and offers the call to whoever is free."
```

## Part 3 — Taking turns

### The idea

`ringall` makes every phone ring for every call. That's noisy, and it's unfair: the quickest hand
gets every call.

`rrmemory` ("round robin with memory") rings **one** member at a time, like dealing cards around a
table. It also remembers where it stopped, so the next call starts with the next member, not the
first. If that member doesn't answer within `timeout` (8 s here), the queue waits `retry` (2 s) and
moves on to the next.

```show
title: Taking turns, one phone at a time (rrmemory)
text: Step through one queue call that nobody answers. Each column is a moment from the PBX's log; the times under it count from the first ring.
simplifies: "The PBX log has whole seconds. The CANCEL that stops each phone, alice's own leg and the music she hears are left out."
scene:
  type: lanes
  lanes: [{carol: carol (1003)}, {bob: bob (1002)}]
  slots: [{t0: "03:57:27 (0 s)"}, {t8: "03:57:35 (8 s)"}, {t10: "03:57:37 (10 s)"}, {t18: "03:57:45 (18 s)"}, {t20: "03:57:47 (20 s)"}]
  from: "this lab's run, Asterisk 20 log on pbx (app_queue), strategy=rrmemory"
simulate:
  - caption: "alice is waiting in the queue. It rings one member only: carol, because the last call ended with bob (round robin with memory, rrmemory)."
    pins: {now: t0}
    mark: {carol.t0: {text: ringing, tone: info}}
  - caption: "8 seconds later, the queue's timeout, the PBX gives up on carol: \"Nobody picked up in 8000 ms\"."
    pins: {now: t8}
    mark: {carol.t8: {text: "no answer, 8000 ms", tone: warn}}
  - caption: "It waits 2 seconds (retry=2) and then rings the next member, bob, again for 8 seconds."
    pins: {now: t10}
    mark: {bob.t10: {text: ringing, tone: info}}
  - caption: "bob doesn't answer either, and the PBX gives up on him at 18 s."
    pins: {now: t18}
    mark: {bob.t18: {text: "no answer, 8000 ms", tone: warn}}
  - caption: "After another 2 s pause the queue is back at carol. One phone at a time, 8 s on and 2 s off, while alice hears music, until someone answers or her 60 s in the queue run out."
    pins: {now: t20}
    mark: {carol.t20: {text: ringing again, tone: info}}
```

**Task 3.** Switch the queue to round robin with memory:

```bash on:pbx
sed -i 's/^strategy=.*/strategy=rrmemory/' /etc/asterisk/queues.conf
asterisk -rx "module reload app_queue.so"
asterisk -rx "queue show support" | head -1
```

```vendors
ios-xe:
  cmd: |
    ! Cisco Unified CME hunt-group types: parallel rings all (like ringall), peer takes turns
    ! round robin from the member after the last one (close to rrmemory), sequential
    ! always starts at the top (like linear), longest-idle picks the longest-free member
    voice hunt-group hunt-tag [ longest-idle | parallel | peer | sequential ]
  doc: https://www.cisco.com/en/US/docs/voice_ip_comm/cucme/admin/configuration/guide/cmecover.html
```

- `sed -i 's/^strategy=.*/strategy=rrmemory/' …` edits the file in place (`-i`): on the line that
  starts with `strategy=`, it replaces the whole value with `rrmemory`.
- `module reload app_queue.so` makes the queue module read the file again.
- `queue show support | head -1` prints only the first line, which names the strategy.

**Predict:** call 3000 from alice, hang up after a few seconds, and call again. Which phone rings
for each call?

### What happened

Measured in this lab: three short queue calls in a row rang bob, then carol, then bob. One call
nobody answered rang them in turn, 8 seconds each with 2 seconds between:

```text
[03:57:27] app_queue.c: Called PJSIP/1003
[03:57:35] app_queue.c: Nobody picked up in 8000 ms
[03:57:37] app_queue.c: Called PJSIP/1002
[03:57:45] app_queue.c: Nobody picked up in 8000 ms
[03:57:47] app_queue.c: Called PJSIP/1003
```

The three short calls answer the Predict: each new call started with the other phone. The log
shows the timing inside one call: carol called at :27, given up at :35 (8 s), a 2-second pause,
bob called at :37, given up at :45, another pause, carol again at :47.

So `rrmemory` is a hunt group that keeps going until the caller's time in the queue runs out, and
doesn't start at the same phone twice in a row. The queue keeps where the last call left off. For
comparison, `linear` would always start with bob, the first `member =>` line. `rrordered` keeps the
file order while also remembering the position.

```quiz
question: "With rrmemory, bob rang for the last call and answered it. Who rings first for the next call?"
choices:
  - text: "carol, the member after the one the last call ended on"
    correct: true
    why: "rrmemory remembers where it left off and starts the next call at the next member, as the measured calls alternated."
  - text: "bob, the first member in queues.conf"
    why: "That's linear, which always starts from the top of the file."
  - text: "Both of them"
    why: "That's ringall. rrmemory rings one member at a time."
```

## Summary

- A ring group or hunt group has no memory. A call queue holds the caller and keeps offering the call to its members until one answers or the caller's time runs out.
- The PBX answers a queue call at once and plays music, so voice packets flow before any agent picks up.
- Music on hold comes from a class, a named source of sound files, which the PBX converts to the call's codec as it plays.
- The strategy decides which member rings: you used one that rings everyone, then one that takes turns and remembers where the last call left off.
- Two timers shape every strategy: how long one member rings, and how long the queue waits before it tries again.
- The queue counts completed calls, abandoned calls and the time callers waited.
- Because every waiting caller holds a channel and a place in line, a flood of calls can fill a queue, so its length needs a cap.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Call queue | A line of waiting callers that the PBX offers to agents | A queue holds callers, not phones |
| Member | An agent's phone that a queue can ring | A queue holds callers, not phones |
| Erlang B and Erlang C | Formulas for the chance that a call is lost without a queue, or has to wait with one | A queue holds callers, not phones |
| Strategy | The rule by which a queue picks the member to ring | Ring strategy |
| Round robin | Taking turns in a fixed circle | Ring strategy |
| Timeout | How long one member rings before the queue gives up on them for now | Ring strategy |
| Retry | The pause before the queue tries again | Ring strategy |
| Wrap-up time | How long the queue leaves a member alone after a call | Ring strategy |
| Music on hold class | A named source of the music that waiting callers hear | Music on hold |
| Holdtime | The time a caller waited before an agent answered | Part 2 |
| Abandoned call | A queue call whose caller hung up while waiting | Part 2 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-pbx-features-call-queue
```

## Security lens

- **A queue answers every call, so it can be filled.** Because the PBX answers at once, each
  waiting caller holds a channel, an RTP stream and a place in line; a burst of automated calls
  (a telephony denial of service, TDoS) can fill the queue so real callers wait or give up. The
  United States Federal Bureau of Investigation (FBI) warned in 2021 that TDoS attacks can disrupt
  emergency call centers ([public service announcement, 17 February 2021](https://www.ic3.gov/PSA/2021/PSA210217)). Watch
  `asterisk -rx "queue show support"` (the Callers list and `A:`), and cap the queue with `maxlen=`.
- **The music is whatever is in the directory.** Every waiting caller hears the files in
  `/var/lib/asterisk/moh`; anyone who can write there chooses what customers hear. Keep it owned by
  root and check it with `asterisk -rx "moh show files"`.
- **Members are just interfaces.** A `member =>` line names a SIP endpoint; whoever can register as
  1002 receives bob's queue calls. Strong, unique SIP passwords (the registration lab) protect the
  queue as much as the phone.

## Further consideration

1. A caller has waited 60 seconds and `Queue()` returns. What should the dial plan do next, and how
   would you tell a full queue from a timeout (`QUEUESTATUS`)?
2. bob is better at billing questions and carol at technical ones. How could penalties or two
   queues send each kind of call to the right agent first?

## Reference

- [Asterisk docs: Queue](https://docs.asterisk.org/Latest_API/API_Documentation/Dialplan_Applications/Queue/): arguments, the timeout, that it doesn't answer the call, `QUEUESTATUS` (Parts 2, 3)
- [Asterisk 22 sample queues.conf](https://github.com/asterisk/asterisk/blob/22/configs/samples/queues.conf.sample): strategies, `timeout`, `retry`, `ringinuse`, `musicclass`, `member =>` syntax (Parts 2, 3); wrap-up time and its default of 0 (Concepts)
- [Technion, Erlang B/C/A in the QED Regime](https://serveng.technion.ac.il/files/Lectures/ErlangABC.pdf): Erlang-B as P(Blocked) for M/M/N/N, Erlang-C as P(Wait > 0) for M/M/N (lecture notes; text read from the PDF stream) (Concepts)
- [Asterisk 22 sample musiconhold.conf](https://github.com/asterisk/asterisk/blob/22/configs/samples/musiconhold.conf.sample): classes, `mode=files`, `directory` (Part 1)
- [Asterisk docs: Answer](https://docs.asterisk.org/Latest_API/API_Documentation/Dialplan_Applications/Answer/): answering a call in the dial plan (Part 2)
- [FBI: Telephony denial of service attacks can disrupt emergency call center operations (2021)](https://www.ic3.gov/PSA/2021/PSA210217): TDoS (Security lens)
