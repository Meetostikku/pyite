# Voicemail and the message-waiting light

## Introduction

**What this series is about.** An office phone system, a PBX (private branch exchange), does much
more than connect one phone to another. It answers for people who are away, rings several phones
for one number, keeps callers waiting in line, and writes down every call. This series, *PBX
features*, builds those four features on the office's Asterisk PBX and reads what each one sends on
the wire.

**The problem in this lab.** When nobody answers, the caller should be able to leave a message,
and the person who was called should find out that it is there without dialing in to check. Both
are jobs for the PBX, not the phone.

**Where it came from.** Message waiting is an old telephone feature, and the Session Initiation
Protocol (SIP) took a while to carry it. R. Mahy's RFC 3842 (Request for Comments 3842, August
2004) explains the gap it filled. Message waiting was shown as a special dial tone, a light on the
phone or an icon. It wasn't clear how a SIP phone should show it, and telephony people saw that as a
shortcoming of SIP. The answer uses the general SIP events framework of SUBSCRIBE and NOTIFY (RFC
3265), which the RFC calls appropriate because it keeps SIP's user mobility and rendezvous features
([RFC 3842 §2](https://www.rfc-editor.org/rfc/rfc3842.html#section-2)).

**Where this lab fits.** It is the first of four labs in the pbx-features series of the Internet
Protocol (IP) telephony module, after the qos series (`voip-qos-priority-queue`). Next come
`voip-pbx-features-ring-groups`, `voip-pbx-features-call-queue` and `voip-pbx-features-cdr`. The
reading `voip-reading-pbx-trunks-and-numbering` explains PBXs and dial plans in more depth.

## Before you start

This lab assumes you can follow a call that rings and is canceled, and know that the office phone
system decides what to do with each number from a list of steps. These lessons cover that:

- `voip-call-flow-ringing-and-cancel`: a phone that rings, `180 Ringing`, and a CANCEL.
- `voip-reading-pbx-trunks-and-numbering`: what a dial plan is.

## Scenario

The office from the call-flow series has grown into a real PBX (private branch exchange) user:
alice (1001), bob (1002) and carol (1003) each have a desk phone, and the Asterisk PBX on the
server LAN (local area network) joins them. Today bob and carol's phones *ring* and wait for a
person, and nobody is at bob's desk: a call to him rings for 10 seconds and then simply ends.

You'll give every phone a mailbox, leave bob a message, find it on the PBX's disk, and make his phone
show that it's there.

| Node | Role | Addresses |
|---|---|---|
| `alice` | desk phone, extension 1001 (pjsua), answers at once | `10.0.1.11/24`, gateway `10.0.1.1` |
| `bob` | desk phone, extension 1002 (pjsua), rings until answered | `10.0.2.12/24`, gateway `10.0.2.1` |
| `carol` | desk phone, extension 1003 (pjsua), rings until answered | `10.0.3.13/24`, gateway `10.0.3.1` |
| `r1` | router (FRR) | eth1 `10.0.10.1/24` → pbx; eth2 `10.0.1.1/24` → alice; eth3 `10.0.2.1/24` → bob; eth4 `10.0.3.1/24` → carol |
| `pbx` | Asterisk 22 PBX: registrar, dial plan, media | `10.0.10.10/24`, gateway `10.0.10.1` |

**What's real here, and what stands in.** The PBX is a real Asterisk 22, and the voicemail, the
files and the SIP (Session Initiation Protocol) messages are what Asterisk really produces. What
stands in:

- **The phones are software.** Each is pjsua, the command-line phone from the pjproject SIP library,
  driven by the `phone` command. They have no speakers or microphones. Each plays a test tone into
  its calls (alice 440 Hz, bob 660 Hz, carol 880 Hz), so anything recorded from alice is her tone.
- **No lamp to look at.** A desk phone would light a lamp for a waiting message. pjsua has none, so
  in Part 3 you read the message that would light it, in bob's log.
- **`r1` only routes.** It runs FRR (the FRRouting suite) and plays no part in voicemail.
- **The Cisco blocks are for comparison.** The `vendors` blocks show how Cisco's call-control
  products set up the same feature. Nothing in the lab runs them.

## Concepts for this lab

### The dial plan runs step by step

**The gist:** the PBX follows a short script for every call, one line at a time.

In Asterisk, a call that arrives from a phone runs through the **dial plan**
(`/etc/asterisk/extensions.conf`). The dial plan is a list of numbered steps, called *priorities*,
for the number dialed. Each step runs one *application*.

`Dial(PJSIP/1002,10)` rings bob's phone for up to 10 seconds. When `Dial()` ends without an answer,
it sets the variable `DIALSTATUS` to `NOANSWER`. Then the call simply goes on to the next step
([Asterisk docs: Dial](https://docs.asterisk.org/Latest_API/API_Documentation/Dialplan_Applications/Dial/)).

Today that next step is `Hangup()`. Whatever you put there instead is what happens to callers
nobody answers.

### Voicemail is the PBX answering the call itself

**The gist:** voicemail isn't on bob's phone. The PBX picks up in his place and records the caller.

`VoiceMail(1002@office,u)` makes the PBX answer alice's call on its own behalf. It plays bob's
"unavailable" greeting (the `u` option), then a beep. Then it records what alice sends until she
hangs up or goes silent
([Asterisk docs: VoiceMail](https://docs.asterisk.org/Latest_API/API_Documentation/Dialplan_Applications/VoiceMail/)).

Mailboxes are listed in `/etc/asterisk/voicemail.conf`. They are grouped in *contexts* (here
`office`), one line per box: `<mailbox> => <PIN>,<name>`. The PIN (personal identification number)
protects the mailbox when someone dials in to listen to it.

### Telling the phone: message waiting

**The gist:** the PBX sends the phone a short note: "you have mail".

A message nobody knows about is no use. Desk phones have a lamp, or an envelope on the screen, for
**MWI** (message waiting indicator).

SIP carries it as an *event package* called `message-summary` (Request for Comments (RFC) 3842). The
PBX sends the phone a `NOTIFY` request. Its body says whether messages are waiting, and how many.

RFC 3842 §3 expects the phone to ask first, with a `SUBSCRIBE`. Many PBXs also send the NOTIFY
*unsolicited*, without being asked. Asterisk does that for endpoints that list `mailboxes=`.

**Why a whole event package for one lamp.** SIP's base methods were designed only to start sessions and
help two parties find each other, and a waiting message is status information with no session attached.
So the message is carried by SIP's general events framework, SUBSCRIBE and NOTIFY
([RFC 3842 §2](https://www.rfc-editor.org/rfc/rfc3842.html#section-2)).

## Part 1 — No answer, then voicemail

### The idea

Today an unanswered call just ends: alice hears ringing for 10 seconds, then nothing. With
voicemail, the PBX stops ringing bob after the same 10 seconds and answers alice itself.

The PBX is in the middle of two calls: one from alice, one it placed to bob. So the two sides see
different things. To bob's phone, the end of the ringing is a CANCEL, exactly as if alice had given
up. To alice, it's a `200 OK` from the PBX.

```show
title: No answer, so the PBX answers
text: Step through a call to bob that nobody picks up, with voicemail after the Dial() step.
simplifies: Step 3 of the dial plan, which only logs DIALSTATUS, is skipped.
tables:
  "pbx: alice's call":
    columns: [step, application, result]
    rows: []
simulate:
  - caption: alice calls 1002. The PBX runs step 2 of the dial plan, Dial(PJSIP/1002,10), and places its own call to bob.
    send:
      - {path: [alice, r1, pbx], label: INVITE 1002, color: "#1c7ed6"}
      - {path: [pbx, r1, bob], label: INVITE, color: "#1c7ed6", at: 0.9}
    tables: {"pbx: alice's call": {set: [["2", "Dial(PJSIP/1002,10)", "ringing"]]}}
  - caption: bob's phone rings and says so. The PBX passes the ringing on to alice.
    send:
      - {path: [bob, r1, pbx], label: 180 Ringing, color: "#868e96"}
      - {path: [pbx, r1, alice], label: 180 Ringing, color: "#868e96", at: 0.9}
  - caption: Ten seconds pass. Dial() gives up and cancels its INVITE to bob, who confirms and ends the ringing with 487.
    send:
      - {path: [pbx, r1, bob], label: CANCEL, color: "#c92a2a"}
      - {path: [bob, r1, pbx], label: 487 Request Terminated, color: "#c92a2a", at: 0.9}
    tables: {"pbx: alice's call": {set: [["2", "Dial(PJSIP/1002,10)", "NOANSWER"]]}}
  - caption: The dial plan goes on to step 4, VoiceMail(). The PBX answers alice's call itself.
    send:
      - {path: [pbx, r1, alice], label: 200 OK, color: "#2b8a3e"}
      - {path: [alice, r1, pbx], label: ACK, color: "#1c7ed6", at: 0.9}
    tables: {"pbx: alice's call": {set: [["4", "VoiceMail(1002@office,u)", "answered"]]}}
  - caption: The greeting is the PBX's own voice, RTP (Real-time Transport Protocol) from the PBX to alice. alice is now in a call with the PBX, not with bob, and bob's phone has stopped ringing.
    send:
      - {path: [pbx, r1, alice], label: RTP greeting, color: "#c2255c"}
```

### See it

First see today's behavior. Open **Capture** on the `alice`–`r1` link with the **SIP** preset and
call bob from alice. Don't answer on bob. Wait about 15 seconds, then hang up:

```show
title: An unanswered call, live
text: Press ▶ Live, then call 1002 from alice and wait. After 10 s of ringing the PBX answers.
live:
  link: alice:eth1
  filter: SIP
  match: INVITE|180|200|ACK|BYE
```

```bash on:alice
phone call 1002
```

```bash on:alice
phone hangup
```

The call rings for 10 seconds and then ends. Asterisk's log (`tail /var/log/asterisk/messages`
on `pbx`) shows why:

```text
app_dial.c: Nobody picked up in 10000 ms
pbx.c: Executing [1002@office:3] NoOp("PJSIP/1001-00000000", "DIALSTATUS=NOANSWER")
pbx.c: Executing [1002@office:4] Hangup("PJSIP/1001-00000000", "")
```

Read it line by line:

- `Nobody picked up in 10000 ms`: `Dial()` gave up after its 10 seconds.
- `Executing [1002@office:3] NoOp(…)`: for number 1002 in context `office`, step 3 ran. `NoOp()`
  does nothing but write its text to the log, here `DIALSTATUS=NOANSWER`. `PJSIP/1001-00000000` is
  the PBX's name for alice's call.
- `Executing [1002@office:4] Hangup(…)`: step 4 ended the call.

**Task 1.** Give each phone a mailbox, and send an unanswered call there. On `pbx`, write the
mailboxes (one PIN each, none of them a default like `1234`):

```bash on:pbx
cat > /etc/asterisk/voicemail.conf <<'CONF'
[general]
format=wav

[office]
1001 => 7305,Alice
1002 => 4826,Bob
1003 => 9174,Carol
CONF
asterisk -rx "module reload app_voicemail.so"
asterisk -rx "voicemail show users"
```

```vendors
ios-xe:
  cmd: |
    ! Cisco Unity Express: a mailbox belongs to a user, who is tied to an extension
    ! (in Asterisk the mailbox is keyed by the number itself)
    voice mailbox owner user3
     description "User 3 mailbox"
     enable
     end
    show voicemail mailboxes
  doc: https://cisco.com/en/US/docs/voice_ip_comm/unity_exp/administrator/AA_and_VM/guide/vmconfig.html
```

| Piece | Meaning |
|---|---|
| `cat > file <<'CONF' … CONF` | write the lines between the two `CONF` markers into the file, replacing it |
| `[general]`, `format=wav` | settings for every mailbox: store messages as WAV (Waveform Audio File Format) files |
| `[office]` | the context the mailboxes belong to |
| `1002 => 4826,Bob` | mailbox 1002, PIN 4826, owner's name Bob |
| `asterisk -rx "…"` | connect to the running Asterisk (`-r`) and run one console command (`-x`) |
| `module reload app_voicemail.so` | make the voicemail module read `voicemail.conf` again |
| `voicemail show users` | list the mailboxes Asterisk now knows |

Then replace the `Hangup()` step: after `Dial()`, the call goes to the number's own mailbox.

```bash on:pbx
sed -i 's/^ same => n,Hangup()$/ same => n,VoiceMail(${EXTEN}@office,u)\n same => n,NoOp(VMSTATUS=${VMSTATUS})\n same => n,Hangup()/' /etc/asterisk/extensions.conf
asterisk -rx "dialplan reload"
asterisk -rx "dialplan show 1002@office"
```

```vendors
ios-xe:
  cmd: |
    ! Cisco Unified CME, SIP phones: the ring timer sits on the line, not in a dial plan;
    ! after 10 s unanswered the call is forwarded to the voicemail pilot number 5010
    voice register dn 1
     call-forward b2bua noan 5010 timeout 10
  doc: https://www.cisco.com/en/US/docs/voice_ip_comm/cucme/admin/configuration/guide/cmetrans.html
```

| Piece | Meaning |
|---|---|
| `sed -i 's/A/B/' file` | edit the file in place (`-i`), replacing text that matches A with B |
| `^ same => n,Hangup()$` | the whole line ` same => n,Hangup()`; it appears once, after `Dial()` |
| ` same => n,` | in a dial plan, "the next step (`n`) of the same number" |
| `VoiceMail(${EXTEN}@office,u)` | first new step: voicemail for the dialed number, with the unavailable greeting |
| `NoOp(VMSTATUS=${VMSTATUS})` | second new step: log how `VoiceMail()` ended |
| `Hangup()` | the old last step, kept at the end; `\n` starts each new line |
| `dialplan reload` | make Asterisk read `extensions.conf` again |
| `dialplan show 1002@office` | print the steps that a call to 1002 in `office` will run |

**Predict:** call bob again with the capture on alice's link, and wait. Of the messages in the card
above, which will this capture show, and which happen out of its sight?

### What happened

The `sed` only changes the step after `Dial()` in the `_100X` pattern, so the dial plan now reads:

```text
'_100X' =>  1. NoOp(call from ${CALLERID(all)} to ${EXTEN})
            2. Dial(PJSIP/${EXTEN},10)
            3. NoOp(DIALSTATUS=${DIALSTATUS})
            4. VoiceMail(${EXTEN}@office,u)
            5. NoOp(VMSTATUS=${VMSTATUS})
            6. Hangup()
```

`_100X` is a pattern: the `_` says so, and `X` stands for any one digit. So these steps run for any
number from 1000 to 1009.

After 10 seconds, `Dial()` cancels its INVITE to bob (bob's phone answers `487 Request
Terminated`, RFC 3261 §9.2) and returns `NOANSWER`. Step 4 then answers alice's call. The
`200 OK` comes from the PBX, 10 seconds after the INVITE. From then on alice is connected to
Asterisk itself, not to bob.

The capture on alice's link shows alice's half only: the messages between alice and the PBX, such
as her INVITE, the `180 Ringing` passed on to her, the PBX's `200 OK` and her ACK (the acknowledgment that
confirms an answered call). The INVITE to bob, the CANCEL and the `487` cross `r1`–`bob`, so a
capture on bob's link would show those.

`${EXTEN}` is the number dialed, so the same three lines give alice and carol voicemail too.

```quiz
question: "With Task 1 done, who sends the `200 OK` that alice receives 10 seconds into her call to bob?"
choices:
  - text: "The PBX, when the dial plan reaches VoiceMail()"
    correct: true
    why: "VoiceMail() answers the call on the PBX's own behalf. bob's phone never answered; its INVITE was canceled."
  - text: "bob's phone, which answers for its voicemail"
    why: "bob's phone only rang. Voicemail lives on the PBX, and bob's phone got a CANCEL and sent 487."
  - text: "Nobody: a call to voicemail is never answered"
    why: "The PBX must answer before it can play a greeting and record: the greeting and the message are RTP in an answered call."
```

```quiz
question: "carol's phone is switched off and not registered. What happens to a call to 1003 now?"
choices:
  - text: "Dial() fails at once (CHANUNAVAIL), and the call goes on to carol's voicemail straight away"
    correct: true
    why: "With no contact for 1003, Dial() can't ring anything, so it returns at once and the next step, VoiceMail(), runs."
  - text: "It rings for 10 seconds first, then goes to voicemail"
    why: "There is no phone to ring: Dial() needs a registered contact, and without one it ends immediately."
  - text: "The call fails, because voicemail needs carol's phone"
    why: "The mailbox and the recording are on the PBX; carol's phone isn't involved."
```

## Part 2 — Leaving a message

### The idea

Once it has answered, `VoiceMail()` plays the greeting, then a beep, and only then starts
recording. In this lab the greeting is built from Asterisk's prompts: "the person at extension",
the digits 1-0-0-2, "is unavailable", then the instructions for leaving a message. A caller who
hangs up before the beep leaves nothing.

```show
title: Greeting, beep, recording
text: Step through what the PBX does once it has answered alice's call.
simplifies: The greeting, the beep and the recording are each drawn as one dot; each is a steady stream of RTP packets.
tables:
  "pbx: /var/spool/asterisk/voicemail/office/1002/INBOX":
    columns: [file, what it holds]
    rows: []
simulate:
  - caption: For about 13 seconds the PBX plays the greeting and the instructions to alice. Nothing is recorded yet.
    send:
      - {path: [pbx, r1, alice], label: RTP greeting, color: "#c2255c"}
  - caption: A beep. Now the PBX records what alice sends.
    send:
      - {path: [pbx, r1, alice], label: RTP beep, color: "#c2255c"}
  - caption: alice's tone arrives as RTP, 50 packets a second, and the PBX writes it to a file in a temporary folder.
    send:
      - {path: [alice, r1, pbx], label: RTP alice's voice, color: "#e8590c"}
  - caption: alice hangs up. The PBX moves the recording and a text file describing it into bob's INBOX. bob now has one new message.
    send:
      - {path: [alice, r1, pbx], label: BYE, color: "#c92a2a"}
    tables:
      "pbx: /var/spool/asterisk/voicemail/office/1002/INBOX":
        set: [["msg0000.wav", "the recording"], ["msg0000.txt", "who, when, how long"]]
```

```show
title: Greeting, beep, recording, in time
text: The same call on a clock, from the PBX's log. Top row, what the PBX plays to alice; bottom row, what it keeps of alice's sound.
simplifies: "The log has whole seconds and names one digit prompt; the other digits play in the same 4 s. The hang-up time is the recording's start plus its duration=9, not a logged time."
scene:
  type: lanes
  lanes: [{out: PBX → alice}, {in: alice → PBX}]
  slots: [{t0: "03:45:41 (0 s)"}, {t2: "03:45:43 (2 s)"}, {t6: "03:45:47 (6 s)"}, {t7: "03:45:48 (7 s)"}, {t13: "03:45:54 (13 s)"}, {t22: about 22 s}]
  from: "this lab's run, Asterisk 20 log on pbx (VoiceMail) and msg0000.txt"
simulate:
  - caption: "VoiceMail() starts and plays the first prompt, \"the person at extension\" (vm-theperson). alice can talk, but nothing is kept yet."
    pins: {now: t0}
    mark: {out.t0: {text: the person at…, tone: info}, in.t0: {text: not recorded, tone: muted}}
  - caption: "Then bob's number as digits (digits/1 and the rest), and \"is unavailable\" (vm-isunavail)."
    pins: {now: t6}
    mark: {out.t2: {text: "digits 1, 0, 0, 2", tone: info}, out.t6: {text: is unavailable, tone: info}}
  - caption: "The instructions for leaving a message (vm-intro) take the next 6 seconds."
    pins: {now: t7}
    mark: {out.t7: {text: instructions (vm-intro), tone: info}}
  - caption: "13 s in: the beep, and the log says \"Recording the message\". Only now does alice's sound count. A caller who hangs up before this leaves nothing."
    pins: {now: t13}
    mark: {out.t13: {text: beep, tone: warn}, in.t13: {text: recording starts, tone: ok}}
  - caption: "alice hangs up. msg0000.txt says duration=9: nine seconds of message, in bob's INBOX with its WAV file."
    pins: {now: t22}
    mark: {in.t22: {text: "hang-up: 9 s kept", tone: ok}}
```

### See it

First try a short call. Run **alice calls bob and hangs up during the greeting (15 s)** from
**Tests**, then look at bob's inbox:

```bash on:pbx
ls -l /var/spool/asterisk/voicemail/office/1002/INBOX/
```

It's empty, or doesn't exist yet. A first try for this lab hung up after about 7 seconds in
voicemail, and found no file either. The log shows the timing:

```text
[03:45:41] VoiceMail("PJSIP/1001-00000000", "1002@office,u")
[03:45:41] Playing 'vm-theperson.gsm'
[03:45:43] Playing 'digits/1.gsm'
[03:45:47] Playing 'vm-isunavail.gsm'
[03:45:48] Playing 'vm-intro.gsm'
[03:45:54] Playing 'beep.gsm'
[03:45:54] app_voicemail.c: Recording the message
```

Each line is a time stamp and one prompt file the PBX played: "the person at", the digits, "is
unavailable", the instructions (`vm-intro`), then the beep. Voicemail started at 03:45:41 and
recording at 03:45:54.

So the greeting and instructions took 13 seconds. Add the 10 seconds of ringing, and a call must
last more than 23 seconds before a single second of message is recorded.

**Task 2.** Leave bob a message: from alice, call 1002 and stay on the line for 28 seconds (or run
**alice calls bob and leaves a message (28 s)**):

```bash on:alice
phone call 1002; sleep 28; phone hangup
```

**Predict:** how long will the recording be, and how big is a WAV file of 8000 samples a second,
2 bytes each?

### What happened

```bash on:pbx
ls -l /var/spool/asterisk/voicemail/office/1002/INBOX/
cat /var/spool/asterisk/voicemail/office/1002/INBOX/msg0000.txt
```

A 28-second call leaves about 28 − 23 = 5 seconds of message. The run measured for this lab held on
a little longer: alice hung up 32 seconds into the call, so 32 − 23 = 9 seconds were recorded:

```text
-rw-rw-rw-    1 asterisk asterisk       293 msg0000.txt
-rw-r--r--    1 asterisk asterisk    146284 msg0000.wav

[message]
origmailbox=1002
context=office
exten=1002
callerchan=PJSIP/1001-00000000
callerid="Alice" <1001>
origdate=Wed Dec 16 03:45:54 AM UTC 2026
duration=9
```

The text file is the message's label: which mailbox (`origmailbox`), which context and number,
which call it came from (`callerchan`), who called (`callerid`), when (`origdate`) and how many
seconds it lasts (`duration`).

Each message is two files in `<spool>/voicemail/<context>/<mailbox>/INBOX`:

- the sound, in every format listed in `format=` (here only `wav`);
- a text file with who called, when and how long the message is.

While alice talks, the recording grows in the mailbox's `tmp` folder (a 66 kB `jnMoAD.wav` in one
measured call). Asterisk moves it into `INBOX` when the recording ends. It numbers messages
`msg0000`, `msg0001` and so on.

**The size checks out.** `soxi`, a tool that reads a sound file's header, reports the WAV as 8000
samples a second, 16-bit, one channel, 9.14 seconds long:

- 8000 samples × 2 bytes = 16,000 bytes a second.
- 9.14 s × 16,000 = 146,240 bytes of sound.
- Plus a 44-byte header: 146,284, the size `ls` showed.

G.711 on the wire was 8 bits a sample. Asterisk stores it decoded, as plain 16-bit samples, so the
file is twice the size of the sound that crossed the network. A 5-second message would be about
80 kB.

**Why did the 15-second call leave nothing?** It hung up 5 seconds into the 13-second greeting,
before the beep, so recording never started. The `minsecs` setting can also throw away messages
shorter than a minimum, but its default is no minimum (`voicemail.conf` sample, Asterisk 22). Size
test calls to ring time + greeting + the message you want.

```quiz
question: "A caller hangs up 20 seconds after dialing bob. What is in bob's INBOX?"
choices:
  - text: "Nothing: 10 s of ringing and 13 s of greeting means recording hadn't started"
    correct: true
    why: "Recording starts at the beep, about 23 s after the INVITE here. A hangup before that leaves no message."
  - text: "A 10-second message"
    why: "The PBX only records after the greeting and the beep. The ringing and the greeting aren't recorded."
  - text: "An empty message file"
    why: "Asterisk records into the mailbox's tmp folder and moves only finished recordings into INBOX; here nothing was recorded."
```

```quiz
question: "Another message, of 5 seconds, is left in WAV format. About how big is its .wav file?"
choices:
  - text: "About 80 kB: 5 s × 8000 samples/s × 2 bytes, plus a 44-byte header"
    correct: true
    why: "Asterisk stores decoded 16-bit samples at 8000 a second: 16,000 bytes a second."
  - text: "About 40 kB, one byte per sample as G.711 sends it"
    why: "That's the size on the wire. The WAV file holds the decoded 16-bit samples, twice as big."
  - text: "About 4 kB, because the tone compresses well"
    why: "format=wav writes plain uncompressed samples, whatever the sound."
```

## Part 3 — The message-waiting NOTIFY

### The idea

bob's inbox now has a message, but his phone doesn't know. You'll add `mailboxes=1002@office` to
bob's endpoint (the PBX's settings for his phone). Then Asterisk sends his phone a `NOTIFY` with
`Event: message-summary` at two moments: when the mailbox changes, and when the phone registers.

The body is a few lines of text (`application/simple-message-summary`, RFC 3842 §5.2):

- `Messages-Waiting: yes` or `no`;
- a `Voice-Message:` line with two counts, new/old, then the urgent new/old counts in brackets.

### See it

Before the change, a fresh registration from bob brings no NOTIFY. Capture on the `bob`–`r1`
link with the **SIP** preset and run **bob registers again**: REGISTER, 401, REGISTER, 200, and
nothing more. (The 401 is the PBX asking bob's phone to prove it knows the password; the second REGISTER
carries that proof.)

**Task 3.** Turn on message waiting for bob. On `pbx`, add `mailboxes=` to his endpoint and reload
the SIP stack; then register bob's phone again:

```bash on:pbx
sed -i '/^\[1002\](phone)$/a mailboxes=1002@office' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
asterisk -rx "pjsip show endpoint 1002" | grep mailboxes
```

```vendors
ios-xe:
  cmd: |
    ! Cisco Unified CME, SIP phones: message waiting on the line, and the voicemail
    ! system (Cisco Unity Express) as the MWI server that sends unsolicited NOTIFYs
    voice register dn 1
     mwi
    sip-ua
     mwi-server dns:server.yourcompany.com unsolicited
  doc: https://www.cisco.com/en/US/docs/voice_ip_comm/cucme/admin/configuration/guide/cmevmail.html
```

| Piece | Meaning |
|---|---|
| `sed -i '/A/a text' file` | edit in place: after every line matching A, add the line `text` |
| `^\[1002\](phone)$` | the line `[1002](phone)`: the start of bob's endpoint, built from the `[phone]` template (the brackets are escaped so they match literally) |
| `mailboxes=1002@office` | the line added: this endpoint's mailbox is 1002 in context `office` |
| `module reload res_pjsip.so` | make PJSIP (the SIP stack Asterisk uses) read `pjsip.conf` again |
| `pjsip show endpoint 1002 \| grep mailboxes` | check that bob's endpoint now lists the mailbox |

**Predict:** bob already has a message waiting. What will the PBX send his phone right after the
REGISTER's `200 OK`, and what will its body say?

```bash on:bob
phone register
```

```show
title: bob's NOTIFY, live
text: Press ▶ Live, then run phone register on bob. After the REGISTER's 200 OK comes a NOTIFY from the PBX.
live:
  link: bob:eth1
  filter: SIP
  match: REGISTER|NOTIFY|200
```

### What happened

Right after the REGISTER's `200 OK`, the PBX sent this (from bob's `/var/log/phone.log`):

```text
NOTIFY sip:1002@10.0.2.12:5060;ob SIP/2.0
From: <sip:1002@10.0.10.10>;tag=oGTWwclEG.2AqF0Sn-QLOaUObzUWl2KL
To: <sip:1002@10.0.2.12;ob>
CSeq: 36632 NOTIFY
Subscription-State: terminated
Event: message-summary
Content-Type: application/simple-message-summary
Content-Length:    49

Messages-Waiting: yes
Voice-Message: 1/0 (0/0)
```

Read it top to bottom:

- **The request line** `NOTIFY sip:1002@10.0.2.12:5060;ob`: a NOTIFY addressed to bob's phone at
  its registered address.
- **`From` / `To`:** from mailbox 1002 on the PBX (10.0.10.10), to bob's phone.
- **`Subscription-State: terminated`:** this NOTIFY belongs to no subscription. bob's phone never
  sent a SUBSCRIBE.
- **`Event: message-summary`** and **`Content-Type`:** which event package this is, and the format
  of the body.
- **The body:** `Messages-Waiting: yes`, and `Voice-Message: 1/0 (0/0)`: 1 new and 0 old messages,
  none urgent.

bob's phone answered `200 OK`, logging `Got unsolicited NOTIFY` and `Received MWI for acc 0`. On a
desk phone, this is the moment the lamp lights. (By then the lab had two messages; this was
measured after the first.)

When alice then left a second message, the PBX sent another NOTIFY on its own, with
`Voice-Message: 2/0 (0/0)`. So the PBX notifies at two moments: when the phone registers (so a phone
that has just rebooted learns the state) and whenever the mailbox changes.

```show
title: The PBX tells bob's phone
text: Step through a registration and a new message once bob's endpoint lists his mailbox, as bob's phone logged them.
simplifies: "The REGISTER's digest challenge (the 401 and the second REGISTER) is left out, and the NOTIFY's From, To and Content headers. pjsua has no lamp; the lamp stands for what a desk phone would show."
scene:
  type: ladder
  parties: [{pbx: pbx (mailbox 1002)}, {bob: bob's phone}]
  from: "this lab's run, bob's /var/log/phone.log (pjsua), Asterisk 20"
start:
  mark: {bob: {text: lamp off, tone: muted}}
simulate:
  - caption: "bob's phone signs in (REGISTER) and the PBX accepts it."
    send:
      - {from: bob, to: pbx, label: sign in (REGISTER), color: "#1c7ed6"}
      - {from: pbx, to: bob, label: ok (200 OK), color: "#2b8a3e", at: 0.9}
  - caption: "At once, without being asked, the PBX sends the mailbox's state (a NOTIFY for the message-summary event). It belongs to no subscription. Its body says: messages waiting, 1 new and 0 old."
    send:
      - from: pbx
        to: bob
        label: you have mail (NOTIFY)
        color: "#7048e8"
        pdu: {proto: SIP NOTIFY, CSeq: 36632 NOTIFY, Event: message-summary, Sub-State: terminated, Messages-Waiting: "yes", Voice-Message: 1/0 (0/0)}
        tag: [Messages-Waiting, Voice-Message]
  - caption: "The phone accepts it, logging \"Got unsolicited NOTIFY\" and \"Received MWI\" (message waiting indicator). On a desk phone the lamp lights."
    send:
      - {from: bob, to: pbx, label: ok (200 OK), color: "#2b8a3e"}
    mark: {bob: {text: lamp on · 1 new, tone: warn}}
  - caption: "alice leaves another message. When it lands in the INBOX the PBX sends a new NOTIFY on its own, with the new count. So it tells the phone at sign-in and at every mailbox change."
    send:
      - from: pbx
        to: bob
        label: you have mail (NOTIFY)
        color: "#7048e8"
        pdu: {proto: SIP NOTIFY, Voice-Message: 2/0 (0/0)}
        new: [Voice-Message]
    mark: {bob: {text: lamp on · 2 new, tone: warn}}
```

That's *unsolicited* MWI, Asterisk's endpoint `mailboxes` option. The standard way is solicited:
the phone sends `SUBSCRIBE` with `Event: message-summary` and gets NOTIFYs for the life of the
subscription (RFC 3842 §3).

<details class="deeper"><summary>Going deeper: solicited MWI in Asterisk</summary>

Asterisk serves subscriptions from the `mailboxes` option in the phone's `aor` section (its address
of record, the SIP address the phone registers), not the endpoint
([Asterisk docs: res_pjsip](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip/)).

</details>

```quiz
question: "bob's phone reboots while a message is waiting. How does it learn to light its lamp again?"
choices:
  - text: "When it registers, the PBX sends it the mailbox's state in a NOTIFY"
    correct: true
    why: "Asterisk sends the unsolicited NOTIFY after each registration as well as on every change, which is what you saw with phone register."
  - text: "Only when the next message arrives"
    why: "A change does send a NOTIFY, but the PBX doesn't wait for one: the registration triggers it too."
  - text: "The phone checks the PBX's spool directory"
    why: "The phone has no access to the PBX's disk; all it knows comes from SIP messages."
```

```quiz
question: "What does `Voice-Message: 2/0 (0/0)` mean?"
choices:
  - text: "2 new messages, 0 old, and none of them urgent"
    correct: true
    why: "The format is new/old, then urgent new/old in brackets (RFC 3842 §5.2)."
  - text: "2 messages left out of a maximum of 0"
    why: "The numbers are counts of new and old messages, not a quota."
  - text: "Message 2 of a total, played 0 times"
    why: "The summary only counts messages; it doesn't describe one message."
```

## Summary

- The dial plan runs one step at a time. When ringing a phone times out, the call goes on to the next step, so that step decides what happens to an unanswered call.
- Voicemail is the PBX answering the call itself: it plays a greeting and a beep, then records the caller.
- A caller who hangs up before the beep leaves no message.
- You found a message on the PBX's disk as two files: the sound, and a text file that says who called, when and for how long.
- The PBX tells the phone about waiting messages with a NOTIFY request, whose body says whether messages are waiting and how many.
- In this lab the NOTIFY is unsolicited: it comes when the phone registers and when the mailbox changes, without the phone asking.
- A guessed mailbox PIN can be a way into the PBX, so default PINs and call-out features need care.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Dial plan | The PBX's list of numbered steps for each number dialed | The dial plan runs step by step |
| Priority | The number of one step in the dial plan | The dial plan runs step by step |
| Dial status | The variable that says how an attempt to ring a phone ended | The dial plan runs step by step |
| Mailbox | The place where the PBX keeps one user's messages, protected by a PIN | Voicemail is the PBX answering the call itself |
| Voicemail context | A named group of mailboxes; here, office | Voicemail is the PBX answering the call itself |
| MWI | Message waiting indicator: the lamp or envelope that says there is a message | Telling the phone: message waiting |
| NOTIFY | The SIP request that carries the mailbox's state to the phone | Telling the phone: message waiting; Part 3 |
| SUBSCRIBE | The SIP request with which a phone asks for NOTIFYs | Telling the phone: message waiting |
| Unsolicited NOTIFY | A NOTIFY sent without a subscription | Telling the phone: message waiting; Part 3 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-pbx-features-voicemail
```

## Security lens

- **Voicemail is a door into the PBX.** Callers who reach a mailbox menu (`VoiceMailMain()`) can
  guess PINs. The United States Federal Communications Commission (FCC) warns that default or
  never-set mailbox passwords are how criminals take over voicemail. A hijacked system may then be
  used to place calls billed to the owner
  ([FCC: Voice mail fraud](https://www.fcc.gov/consumers/guides/voice-mail-fraud-beware)).
  Asterisk's own sample `voicemail.conf` ships an example box `1234` with PIN `4242`: never deploy
  a copied sample. Audit with `asterisk -rx "voicemail show users"` and `grep "=>"
  /etc/asterisk/voicemail.conf`.
- **Toll fraud through call-out features.** Some features let a caller dial out from the PBX:
  voicemail menus that offer it, and DISA (Direct Inward System Access, Asterisk's `DISA()`: an
  outside caller gets an internal dial tone). They turn a guessed PIN into free calls. Asterisk's
  `DISA()` docs warn it may compromise the PBX's security, and `VoiceMailMain(s)` skips the PIN check
  entirely ([Asterisk docs: DISA](https://docs.asterisk.org/Latest_API/API_Documentation/Dialplan_Applications/DISA/),
  [VoiceMailMain](https://docs.asterisk.org/Latest_API/API_Documentation/Dialplan_Applications/VoiceMailMain/)).
  Grep the dial plan for `DISA(` and `VoiceMailMain(`, and keep outside callers in a context that
  cannot reach trunks.
- **Messages are files.** Anyone with a shell on the PBX can read every recording in
  `/var/spool/asterisk/voicemail`. Keep the spool's owner and permissions tight and the backups
  encrypted.
- **Spoofed NOTIFY.** An unsolicited NOTIFY carries no proof of who sent it; anyone who can reach
  the phone's port 5060 can light its lamp. Phones should accept SIP only from their PBX (an
  `nft` rule, or SIP over TLS (Transport Layer Security), covered in `voip-reading-sip-security`).

## Further consideration

1. Callers here wait 23 seconds before they can leave a message. Which two settings would you change
   to make that shorter, and what would each cost?
2. bob is on another call. Should a call to him go to voicemail at once, with the "busy" greeting?
   Which `DIALSTATUS` would you test, and which VoiceMail() option plays that greeting?

## Reference

- [Asterisk docs: Dial](https://docs.asterisk.org/Latest_API/API_Documentation/Dialplan_Applications/Dial/): the timeout, `DIALSTATUS` values (Parts 1, 2)
- [Asterisk docs: VoiceMail](https://docs.asterisk.org/Latest_API/API_Documentation/Dialplan_Applications/VoiceMail/): mailbox@context, the `u`, `b` and `s` options, `VMSTATUS` (Parts 1, 2)
- [Asterisk 22 sample voicemail.conf](https://github.com/asterisk/asterisk/blob/22/configs/samples/voicemail.conf.sample): mailbox lines, `format`, `minsecs`, `maxsilence`, the example box 1234 (Part 2, Security lens)
- [Asterisk docs: res_pjsip](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip/): `mailboxes` on the endpoint (unsolicited) and the AOR (subscriptions) (Part 3)
- `asterisk -h` (in the lab): `-r` connects to the running Asterisk, `-x` runs one command (Parts 1, 3)
- [GNU sed manual](https://www.gnu.org/software/sed/manual/sed.html): `-i`, the `s` and `a` commands (Parts 1, 3)
- [RFC 3842](https://www.rfc-editor.org/rfc/rfc3842.html): the `message-summary` event package, subscriptions (§3), the body syntax (§5.2) (Part 3); R. Mahy, August 2004, §2 background: why SIP needed it and why it uses SIP events (Concepts, Introduction)
- [RFC 3261 §9](https://www.rfc-editor.org/rfc/rfc3261.html#section-9): CANCEL and the `487` answer (Part 1)
- [FCC: Voice mail fraud](https://www.fcc.gov/consumers/guides/voice-mail-fraud-beware): default PINs and hijacked mailboxes (Security lens)
- [Asterisk docs: DISA](https://docs.asterisk.org/Latest_API/API_Documentation/Dialplan_Applications/DISA/), [VoiceMailMain](https://docs.asterisk.org/Latest_API/API_Documentation/Dialplan_Applications/VoiceMailMain/): dial-in features and the `s` option (Security lens)
