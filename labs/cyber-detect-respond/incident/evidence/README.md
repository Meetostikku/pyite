# Evidence: collect in order of volatility, hash it, keep the custody log

## Introduction

**The problem.** Before anyone removes the intruder's files, the evidence must be collected: what is running, what is connected, and what the intruder left on disk. It disappears at different speeds, a network connection in seconds and a file only when someone deletes it. And evidence is only useful if someone else can trust it later, so every item needs a fingerprint that proves it hasn't changed, and a record of who collected it, when and how.

**Where it came from.** `soc-reading-incident-response` tells why the evidence guide this lab follows, Request for Comments (RFC) 3227 from 2002, was written: reinstalling a system had become the easy option, and collecting evidence the hard one. The finer order for a running system comes from a second guide, the National Institute of Standards and Technology's (NIST's) Special Publication (SP) 800-86, Guide to Integrating Forensic Techniques into Incident Response, from August 2006. Concepts uses both.

**Where this lab fits.** This is the third of five labs in the `soc-incident` series of the Detect and respond module. It collects from `srv1` as `soc-incident-contain` left it, still running, and the evidence store it fills is the list `soc-incident-eradicate-recover` removes the intruder's footholds from.

## Before you start

- `soc-incident-contain`: the command-and-control (C2) block, the quarantine and the locked account are
  in place.
- `soc-reading-incident-response`, section "Evidence", for order of volatility, hashes and chain of custody.
- Basics assumed: that every running program is a process with a number, and that the shell can send a
  command's output to a file.

## Scenario

`srv1` is contained but still running, with the intruder's implant (the program it left running) still
trying to call out every 20 seconds. Before anyone removes anything, the evidence must be collected:
what is running now, what is connected now, and the files the intruder left. You collect it from `siem`,
the analyst's workstation, into the evidence store `/srv/evidence/IR-1`, and you leave a manifest and a
custody log that would let someone else trust it.

| Node | Role in this lab | Addresses |
|---|---|---|
| `srv1` | the system the evidence comes from; reached as `analyst` over Secure Shell (SSH) | `eth1` `192.168.20.10/24` |
| `siem` | the analyst's workstation and evidence store; `ssh srv1` logs in as `analyst` | `eth1` `192.168.40.10/24` |
| `fw1` | the C2 block and the quarantine, from the last lab | `eth2` `192.168.20.1/24`, `eth4` `192.168.40.1/24` |

> **What's real here.** A lab node is a container, so it can't have its memory imaged the way a forensic
> tool images a real machine's random-access memory (RAM). Instead you hash the program a process is
> running through `/proc`, which is what a responder does when memory imaging isn't possible. Everything
> else is collected exactly as on a server.

## Concepts for this lab

### Order of volatility

Evidence disappears at different speeds. A network connection lasts seconds; a file lasts until someone
deletes it. RFC 3227 §2.1 says to collect the most volatile first. For a running operating system, the
NIST gives a finer order in SP
800-86 §5.2.1.3: network connections, login sessions, the contents of memory, running processes, open
files, network configuration, the system's time. Only after the volatile data come the files on disk.

This lab follows that order with four volatile items, then five files:

| Order | Item | Command on srv1 | Gone when |
|---|---|---|---|
| 1 | `connections.txt` | `ss -tanp` | seconds: the implant's connection lasts one try |
| 2 | `logins.txt` | `who; loginctl list-sessions` | a logout |
| 3 | `implant-exe.txt` | `sha256sum /proc/<pid>/exe` and the command line | the process ends |
| 4 | `processes.txt` | `ps -eo pid,ppid,user,lstart,cmd` | a reboot |
| 5–9 | journal, two unit files, `authorized_keys`, the program | `journalctl -o export`, `cat` | deletion |

### Collect without writing on the evidence

RFC 3227 §2.2 warns against running programs that change what you are collecting. The less you write on
`srv1`, the better. So every command runs on `srv1` over SSH, and its output goes straight into a file on
`siem`:

```text
ssh srv1 "sudo ss -tanp" > connections.txt
```

`ssh srv1 "…"` runs the command on `srv1` as `analyst`; `sudo` makes it run as root, so it sees every
process; the `>` is on `siem`, so the file is written there. Your SSH login is itself a new session on
`srv1`: that is unavoidable, and it is why every step is recorded.

RFC 3227 asks for more than this lab does, and the gap is worth knowing. "Don't trust the programs on
the system," it says: run your own tools from protected, read-only media, statically linked so they need
no libraries from the suspect machine. Even then, it warns, a rootkit (software that hides an intruder)
installed as a loadable kernel module may mean your tools aren't giving you a full picture of the system
([RFC 3227 §2.2 and §5](https://www.rfc-editor.org/rfc/rfc3227.html#section-5)).

This lab runs srv1's own ss and ps over SSH, which is quick and leaves little behind, but trusts that
the intruder didn't replace them. A real collection kit removes that trust, and its own authenticity is
something the RFC says you should be prepared to testify to.

### /proc/PID/exe: the program as it runs

Linux shows every process under `/proc/<pid>/`. `exe` is a link to the program the process runs, and
reading through it gives the bytes the kernel loaded, **even if the file was deleted from disk** after
the program started, a trick intruders use. `cmdline` holds the arguments, separated by zero bytes. A
hash of `/proc/<pid>/exe` taken now can be compared with the file copied later: if they match, the file on
disk is the program that was running.

### The manifest and the custody log

A **manifest** lists each evidence file with its SHA-256 hash (from the Secure Hash Algorithm 2 family).
`sha256sum -c` checks every file against it later. A **custody log** records, per item, who collected it,
when, from where and how (RFC 3227 §4.1). In this lab it is a tab-separated file, `custody.tsv`, with one
line per item: `item`, `collected_utc` (Coordinated Universal Time (UTC)), `collected_by`, `source` and
`command`.

## Part 1 — The volatile items first

### See it

```show
title: Collecting from srv1 without writing on it
text: Step through the four volatile items, each run on srv1 and saved on siem.
tables:
  "siem: /srv/evidence/IR-1":
    columns: [item, collected]
    rows: []
simulate:
  - caption: "siem logs in to srv1 as analyst, the one connection the quarantine allows, and runs ss. The output comes back over the same connection and is written on siem."
    send: [{path: [siem, sw1, fw1, srv1], label: "sudo ss -tanp", color: "#1c7ed6"}, {path: [srv1, fw1, sw1, siem], label: connections, color: "#2b8a3e", at: 1}]
    tables: {"siem: /srv/evidence/IR-1": {set: [[connections.txt, "1st"]]}}
  - caption: "Next who is logged in. You will see yourself: each collection is an analyst session."
    send: [{path: [srv1, fw1, sw1, siem], label: logins, color: "#2b8a3e"}]
    tables: {"siem: /srv/evidence/IR-1": {set: [[logins.txt, "2nd"]]}}
  - caption: "Then the running implant: the hash of /proc/PID/exe and its command line."
    send: [{path: [srv1, fw1, sw1, siem], label: "exe hash", color: "#2b8a3e"}]
    tables: {"siem: /srv/evidence/IR-1": {set: [[implant-exe.txt, "3rd"]]}}
  - caption: "Then every process with its parent, owner and start time. Four volatile items saved on siem, nothing written on srv1's disk."
    send: [{path: [srv1, fw1, sw1, siem], label: processes, color: "#2b8a3e"}]
    tables: {"siem: /srv/evidence/IR-1": {set: [[processes.txt, "4th"]]}}
```

```show
title: "Four volatile items, most fleeting first"
text: "Step through Task 1's grab lines in order: each runs on srv1 and is saved on siem."
simplifies: "The commands are cut to the program's name; the process ID 788 and the connection are from this lab's run. The custody line each grab writes isn't shown."
scene:
  type: lanes
  from: "soc-incident-evidence, Task 1 (grab over SSH from siem; ss, who, /proc, ps on srv1)"
  lanes: [{srv1: "srv1: runs"}, {siem: "siem: saves"}]
  slots: [{conn: "1 connections"}, {logins: "2 login sessions"}, {exe: "3 the running program"}, {procs: "4 every process"}]
  items:
    - {id: s_conn, lane: srv1, at: conn, text: "sudo ss -tanp", hidden: true}
    - {id: f_conn, lane: siem, at: conn, text: connections.txt, hidden: true}
    - {id: s_log, lane: srv1, at: logins, text: "who; loginctl", hidden: true}
    - {id: f_log, lane: siem, at: logins, text: logins.txt, hidden: true}
    - {id: s_exe, lane: srv1, at: exe, text: "sha256sum /proc/788/exe", hidden: true}
    - {id: f_exe, lane: siem, at: exe, text: implant-exe.txt, hidden: true}
    - {id: s_ps, lane: srv1, at: procs, text: "ps -eo …,lstart,cmd", hidden: true}
    - {id: f_ps, lane: siem, at: procs, text: processes.txt, hidden: true}
simulate:
  - caption: "Connections first: they last seconds. The implant's try toward 203.0.113.99 is in SYN-SENT, still blocked by fw1, and gone when the try ends."
    pins: {now: conn}
    add: [s_conn, f_conn]
    mark: {f_conn: {text: SYN-SENT to .99, tone: warn}}
  - caption: "Then who is logged in, gone at a logout. Only analyst sessions: yours. Each collection is itself a session on srv1, which is why every step is logged."
    pins: {now: logins}
    add: [s_log, f_log]
    mark: {f_log: info}
  - caption: "Then the running implant: the hash of /proc/788/exe and its command line, gone when the process ends. Reading through /proc works even if the file was deleted from disk."
    pins: {now: exe}
    add: [s_exe, f_exe]
    mark: {f_exe: {text: hash af99ca2c…, tone: warn}}
  - caption: "Last of the volatile items, every process with its parent, owner and start time, gone at a reboot. Four files on siem, and nothing written on srv1's disk. The files on disk come next, in Part 2."
    pins: {now: procs}
    add: [s_ps, f_ps]
    mark: {f_ps: ok}
```

### Do it

**Task 1.** On `siem`, collect the four volatile items into `/srv/evidence/IR-1` in this order, each with
a line in `custody.tsv`.

First a small helper, so that every item is saved and logged the same way:

```bash on:siem
mkdir -p /srv/evidence/IR-1 && cd /srv/evidence/IR-1
printf 'item\tcollected_utc\tcollected_by\tsource\tcommand\n' > custody.tsv
grab() { f=$1; shift; ssh -n srv1 "sudo $*" > "$f"; printf '%s\t%s\t%s\t%s\t%s\n' "$f" "$(date -u +%FT%TZ)" analyst srv1 "$*" >> custody.tsv; }
```

| Part | Meaning |
|---|---|
| `grab file command…` | run the command on srv1 with sudo, save its output as the file on siem, then append one custody line |
| `ssh -n` | don't read from the keyboard (so `grab` also works inside scripts) |
| `date -u +%FT%TZ` | the time now in UTC, as `2026-12-18T05:07:02Z` |
| `printf '%s\t…'` | the five fields, separated by tabs |

The implant runs for about 18 of every 20 seconds. Check it is running (`ssh srv1 pgrep -x dbus-helper`
prints a process ID), then:

```bash on:siem
grab connections.txt ss -tanp
grab logins.txt 'sh -c "who; loginctl list-sessions --no-pager"'
grab implant-exe.txt 'sh -c "p=\$(pgrep -x dbus-helper | head -1); ls -l /proc/\$p/exe; sha256sum /proc/\$p/exe; tr \"\\0\" \" \" < /proc/\$p/cmdline; echo"'
grab processes.txt ps -eo pid,ppid,user,lstart,cmd
```

The third line runs a small shell on `srv1`: find the implant's process ID with `pgrep -x`, show where its
`exe` link points, hash it, and print its command line with the zero bytes turned into spaces (`tr`).
The backslashes stop `siem`'s shell from expanding `$p` before the command reaches `srv1`.

The program exists only while a poll is open. If the poll ends while you collect, `implant-exe.txt` has
no hash (`pgrep` found nothing) and `connections.txt` has no `203.0.113.99:8080` line. Wait for the next
poll and run all four `grab` lines again. Every new `grab` appends a custody line, so first delete the
four old lines from `custody.tsv`, or the log records items you no longer hold. The lab's solution does
this in a loop: it waits for a poll to start, so the whole window is left for the four items.

```bash on:siem
grep 203.0.113 connections.txt
cat implant-exe.txt
```

```text
SYN-SENT 0      1      192.168.20.10:51672  203.0.113.99:8080  users:(("dbus-helper",pid=788,fd=4))
lrwxrwxrwx 1 root root 0 Dec 18 05:07 /proc/788/exe -> /usr/local/sbin/dbus-helper
af99ca2cdf562355d9cd79c47e506bd0db49426d80c4a8b8fbf4a28e1aa79967  /proc/788/exe
/usr/local/sbin/dbus-helper -s -m 18 -o /dev/null -A Mozilla/5.0 http://203.0.113.99:8080/api/v1/poll?id=srv1
```

Your process ID and hash will differ (the hash depends on the lab's processor type).

### What happened

In a few seconds you saved a picture of `srv1` that a reboot would have wiped: the implant in
`SYN-SENT` toward 203.0.113.99 (still trying, still blocked), its full command line with the C2 address
and the disguise (`-A Mozilla/5.0` makes it claim to be a browser), and its parent process `1`, systemd,
which means a unit started it. `logins.txt` shows only `analyst` sessions: yours. `deploy` is gone, as the
last lab left it.

```quiz
question: "Why collect the connections before the process list?"
choices:
  - text: "The implant's connection exists only while one try lasts; the process list changes more slowly"
    correct: true
    why: "SP 800-86 puts network connections first because they time out or close; processes usually last longer."
  - text: "ss needs root and ps doesn't"
    why: "Both run with sudo here; the order is about how fast each kind of evidence disappears."
  - text: "Because the process list includes the connections"
    why: "It doesn't: ps shows processes, ss shows sockets. You need both."
```

## Part 2 — Then the files

### Do it

**Task 2.** Still in `/srv/evidence/IR-1` on `siem` (and with `grab` defined), collect the journal, the
two unit files, `deploy`'s `authorized_keys` and the dropped program.

```bash on:siem
grab journal.export journalctl -o export
grab dbus-helper.service cat /etc/systemd/system/dbus-helper.service
grab dbus-helper.timer cat /etc/systemd/system/dbus-helper.timer
grab authorized_keys cat /home/deploy/.ssh/authorized_keys
grab dbus-helper.bin cat /usr/local/sbin/dbus-helper
```

| Part | Meaning |
|---|---|
| `journalctl -o export` | the whole journal in the journal's own export format, every field of every entry, which `journalctl --file` and other tools can read back |
| `cat FILE` | the file's exact bytes; `sudo cat` reads files `analyst` couldn't |

Compare the running program with the file you copied:

```bash on:siem
sha256sum dbus-helper.bin
cut -f1,2 custody.tsv
```

### What happened

The hash of `dbus-helper.bin` is the same as the one in `implant-exe.txt`: the file on disk is the
program that was running. The custody log shows the order you worked in, each volatile item before every
file. The unit files explain the implant's parent: `dbus-helper.timer` starts `dbus-helper.service` 20
seconds after each start, and the service runs the program once.

```show
title: The timer that keeps the implant coming back
text: "Step through the two unit files you collected, as systemctl cat prints them on srv1."
simplifies: "Output of a run of this lab's solution (Dec 21); the timer's [Install] section and the end of the poll URL are left out."
scene: {type: terminal, host: "analyst@siem", prompt: "$", from: "soc-incident-evidence, systemctl cat on srv1 over SSH (systemd 257, Debian 13)"}
simulate:
  - caption: "The timer: OnActiveSec=5s starts the service 5 seconds after the timer is started; OnUnitActiveSec=20s starts it again 20 seconds after each start."
    run:
      cmd: 'ssh -n srv1 "sudo systemctl cat dbus-helper.timer"'
      out: |
        # /etc/systemd/system/dbus-helper.timer
        [Unit]
        Description=D-Bus session helper timer

        [Timer]
        OnActiveSec=5s
        OnUnitActiveSec=20s
        AccuracySec=1s
      hl: {"OnUnitActiveSec=20s": bad, "OnActiveSec=5s": warn}
  - caption: "The service is Type=oneshot: it runs its ExecStart line once and is done. Its name and description pose as a normal D-Bus helper."
    run:
      cmd: 'ssh -n srv1 "sudo systemctl cat dbus-helper.service"'
      out: |
        # /etc/systemd/system/dbus-helper.service
        [Unit]
        Description=D-Bus session helper

        [Service]
        Type=oneshot
        ExecStart=-/usr/local/sbin/dbus-helper -s -m 18 -o /dev/null -A "Mozilla/5.0" http://203.0.113.99:…
      hl: {"Type=oneshot": info, "Description=D-Bus session helper": warn}
  - caption: "ExecStart runs the dropped program with the C2 address. -m 18 makes it give up after 18 seconds, and the leading - tells systemd to ignore its failure. The address is cut here; it is the whole poll URL, as in Part 1."
  - caption: "So no process has to run all the time: systemd itself brings the implant back every 20 seconds. The timer is the persistence, which is why eradication starts with it."
```

```quiz
question: "The hash of /proc/788/exe matches dbus-helper.bin. What does that prove, and what doesn't it?"
choices:
  - text: "The file on disk is the program that ran; it doesn't prove who put it there"
    correct: true
    why: "Equal hashes mean equal bytes. Who installed it comes from other evidence: the sudo lines in the journal."
  - text: "The program is harmless, since it matches a known file"
    why: "A hash says nothing about intent. You'd compare it with known files (here it equals curl's) to learn what it is."
  - text: "Nothing, because the copy changed the file's time stamps"
    why: "A hash covers the content only, not time stamps; and cat doesn't change the original's content."
```

## Part 3 — Seal it: the manifest

### Do it

**Task 3.** Write a SHA-256 manifest `SHA256SUMS` of the nine evidence files, and check it.

```bash on:siem
cd /srv/evidence/IR-1
sha256sum connections.txt logins.txt implant-exe.txt processes.txt journal.export dbus-helper.service dbus-helper.timer authorized_keys dbus-helper.bin > SHA256SUMS
sha256sum -c SHA256SUMS
```

```text
connections.txt: OK
logins.txt: OK
implant-exe.txt: OK
…
dbus-helper.bin: OK
```

```show
title: What sha256sum -c catches
text: "Step through a check of the manifest, then the same check on a copy where one line was added to processes.txt."
simplifies: "A run of this lab's solution (Dec 21); its manifest lists processes.txt first. The hashes are cut to their first 20 digits. The edit is made in a copy of the folder, /tmp/ev (cp -a, then cd), never on the evidence."
scene: {type: terminal, host: "root@siem", prompt: "#", from: "soc-incident-evidence, Task 3 on siem (sha256sum, GNU coreutils)"}
simulate:
  - caption: "The manifest holds one SHA-256 hash per evidence file, nine lines. The last one, af99ca2c…, is dbus-helper.bin: the same hash as /proc/833/exe in Part 1."
    run:
      cmd: cut -c1-20 SHA256SUMS
      out: |
        323c7835b7d728b6d1a0
        bfaed6816d4c8be42c65
        …
        af99ca2cdf562355d9cd
      hl: {af99ca2cdf562355d9cd: info}
  - caption: "sha256sum -c hashes each named file again and compares. Every file says OK, and the exit status is 0."
    run:
      cmd: 'sha256sum -c SHA256SUMS; echo "exit $?"'
      out: |
        processes.txt: OK
        connections.txt: OK
        …
        dbus-helper.bin: OK
        exit 0
      hl: {"exit 0": ok}
  - caption: "On a copy, someone adds one note line to processes.txt. Its hash is now completely different: 82566adc… instead of 323c7835…."
    run:
      cmd: "echo 'note: pid 788 is the implant' >> processes.txt; sha256sum processes.txt | cut -c1-20"
      out: "82566adce6c1cb58083e"
      hl: {82566adce6c1cb58083e: bad}
  - caption: "The check names exactly the file that changed, keeps OK for the other eight, warns, and exits 1. That is why notes go in a separate file and the evidence is never edited."
    run:
      cmd: 'sha256sum -c SHA256SUMS; echo "exit $?"'
      out: |
        processes.txt: FAILED
        connections.txt: OK
        …
        dbus-helper.bin: OK
        sha256sum: WARNING: 1 of 9 computed checksums did NOT match
        exit 1
      hl: {"processes.txt: FAILED": bad, "1 of 9 computed checksums did NOT match": bad}
```

### What happened

The manifest fixes the evidence's content at this moment. Anyone can run `sha256sum -c SHA256SUMS`
later; a single changed byte in any file prints `FAILED` for that file. The manifest doesn't cover
`custody.tsv`, which grows as the evidence is handled: in a real case each hand-over adds a line there,
and the manifest's own hash goes into the case record.

```quiz
question: "A colleague edits processes.txt to add a note. What does sha256sum -c show, and what should they have done?"
choices:
  - text: "processes.txt: FAILED; notes belong in a separate file, and the evidence is never edited"
    correct: true
    why: "Any change gives a different hash. Analysis goes in notes or the record; the collected files stay as they were."
  - text: "Still OK, because sha256sum ignores added lines"
    why: "Every byte counts: adding a line changes the hash completely."
  - text: "An error, because the file is open"
    why: "sha256sum reads the file as it is; the result is a mismatch, not an error."
```

## Summary

- Evidence disappears at different speeds, so you collected the most volatile items first: connections,
  logins, the running program, then the process list.
- Every command ran on the server over SSH, and its output was written on the analyst's workstation, so
  that as little as possible changed on the server.
- Linux still gives access to the program a process is running, even when its file has been deleted from
  disk.
- The running program's hash matched the file you copied later, which shows that the file on disk is the
  program that ran.
- The parent process and the unit files explained how the implant kept coming back.
- Each item has a line in the custody log: who collected it, when, from where and with which command.
- You sealed nine files with a manifest of hashes. One changed byte makes the check fail for that file.
- This collection trusts the server's own tools. A real kit brings its own from read-only media.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Order of volatility | Collecting what disappears fastest first | Concepts for this lab |
| Volatile data | Evidence that a logout, an ending process or a reboot wipes | Concepts for this lab |
| Manifest | A list of every evidence file with its hash | Concepts for this lab |
| Custody log | Who collected each item, when, from where and how | Concepts for this lab |
| Hash | A SHA-256 fingerprint of a file's bytes, used to compare and to check later | Concepts for this lab |
| Rootkit | Software that hides an intruder, possibly inside the kernel | Concepts for this lab |
| Journal export | The whole journal in its own format, with every field of every entry | Part 2 |
| Unit file | The file that tells systemd what to start, and when | Part 2 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check soc-incident-evidence
```

## Security lens

- An intruder with root on `srv1` can replace `ps`, `ss` and `sha256sum` there with versions that hide
  things; RFC 3227 §2.2 says not to trust the system's own programs. A responder brings tools on
  read-only media or compares results with what the network saw (fw1's drop log, Suricata's events).
- The evidence store holds the intruder's program and a copy of the journal. Keep `/srv/evidence` to the
  response team (`chmod 700`), and never run `dbus-helper.bin`.
- Your collection logins are in `srv1`'s journal from now on. A timeline built later must tell your
  actions from the intruder's: the custody log's times and the `analyst` account make that possible.

## Further consideration

1. The journal export is the largest file. What would you lose by exporting only the last hour, and how
   would you justify the choice in the custody log?
2. If `srv1` were a cloud virtual machine, what could you collect that a container can't give you
   (a memory image, a disk snapshot), and what would that change in the order?

## Reference

- [RFC 3227](https://www.rfc-editor.org/rfc/rfc3227.html), February 2002: reinstalling as the easy option (§1, Introduction); order of volatility (§2.1), things to avoid (§2.2), including not trusting the programs on the system, tools on read-only media, statically linked, rootkits as kernel modules, testifying to your tools (§5), collection steps (§3.2), chain of custody (§4.1)
- [NIST SP 800-86, Guide to Integrating Forensic Techniques into Incident Response (August 2006)](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-86.pdf): the title and date (Introduction); the order of volatile operating system data (§5.2.1.3), message digests to verify copies (§4)
- [NIST CSWP 29, CSF 2.0](https://nvlpubs.nist.gov/nistpubs/CSWP/NIST.CSWP.29.pdf): RS.AN-06 and RS.AN-07, records and data with integrity and provenance preserved (Concepts)
- [proc(5)](https://manpages.debian.org/trixie/manpages/proc.5.en.html): `/proc/<pid>/exe` and `/proc/<pid>/cmdline` (Concepts, Part 1)
- [ss(8)](https://manpages.debian.org/trixie/iproute2/ss.8.en.html), [ps(1)](https://manpages.debian.org/trixie/procps/ps.1.en.html), [who(1)](https://manpages.debian.org/trixie/coreutils/who.1.en.html), [loginctl(1)](https://manpages.debian.org/trixie/systemd/loginctl.1.en.html): the volatile items (Part 1)
- [journalctl(1), `-o export`](https://manpages.debian.org/trixie/systemd/journalctl.1.en.html) and [the journal export format](https://systemd.io/JOURNAL_EXPORT_FORMATS/): the journal item (Part 2)
- [systemd.timer(5)](https://manpages.debian.org/trixie/systemd/systemd.timer.5.en.html) and [systemd.service(5)](https://manpages.debian.org/trixie/systemd/systemd.service.5.en.html): `OnUnitActiveSec`, `Type=oneshot`, the `-` prefix on `ExecStart` (Part 2)
- [sha256sum(1)](https://manpages.debian.org/trixie/coreutils/sha256sum.1.en.html) and [FIPS
  180-4](https://csrc.nist.gov/pubs/fips/180-4/upd1/final): the manifest and SHA-256 (Part 3)
