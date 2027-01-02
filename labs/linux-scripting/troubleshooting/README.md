# Script troubleshooting

## Introduction

**What this lab is about, and the problem it solves.** A script that has run for weeks is trusted, so when it misbehaves, the report usually describes what someone saw, not what went wrong. Troubleshooting is the work between the two: making the failure happen again, watching the script run, and changing as little as possible to fix it. This lab practices a method for that on four tickets, with the two tools bash administrators reach for first, the shell's own trace and ShellCheck.

**The story so far.** The primer `bash-primer` tells how Stephen Bourne's shell made a file of commands into a program, and `bash-scripts-automation` tells where ShellCheck came from.

**Where tracing came from.** Tracing isn't a modern addition. Bourne's 1978 paper describes two options for finding mistakes in shell scripts. One prints lines as they are read, and the other, the one used in this lesson, prints commands as they are run. He considered the second more useful for mistakes in the flow of control, that is, for finding out *which* commands ran and in what order ([Bourne 1978](https://archive.org/details/bstj57-6-1971)).

**Where this lab fits.** This is the module's last lab. It follows the reading `bash-reading-git-history`, and its scripts use what the `bash-scripts` series taught, from `bash-scripts-conditions` to `bash-scripts-automation`.

## Before you start

- `bash-scripts-conditions`, `bash-scripts-input-loops`, `bash-scripts-functions-errors`, `bash-scripts-expansions`: the constructs these scripts use.
- `bash-scripts-automation`: a script run by a systemd service and timer.
- `shell-files-expansion`: word splitting, globbing and quoting.

You should also be able to read a bash script of a few dozen lines and edit a file in the terminal.

## Scenario

The office's admin scripts have been running for a month. Four tickets about them are waiting. Each ticket is about one small fault in one script.

Each user describes what they saw, and that is not always where the fault is. So work the tickets one at a time, in the same five steps:

1. Reproduce the failure where it happens.
2. Trace the script.
3. Read what the tools tell you.
4. Fix the cause with the smallest change.
5. Confirm with the user's own command.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

| Ticket | From | What they wrote |
|---|---|---|
| 1 | the web team | "`site-report` works every time I run it, but the 06:00 timer run fails. Nothing has changed." |
| 2 | bob | "`archive-old` is supposed to empty `/srv/reports/old`, but some files stay behind, and it prints `cannot stat` errors." |
| 3 | the office manager | "`quota-report` lists two people over the limit, then says *0 users over quota*." |
| 4 | the operations team | "`health-check` stops after two lines. No error message, no `done` at the end." |

The **Tests** panel has one button per ticket that runs the user's own command. You are `root` on `srv1`. The scripts are in `/usr/local/bin`; open them with `less` or your editor (`shell-text-editing`).

> **What's real here.** `srv1` and `ws1` are containers on the lab's virtual machine (VM), and they share its Linux kernel. Inside `srv1`, systemd 257, its journal, GNU Bash 5.2.37 and ShellCheck 0.10.0 are the real programs, so every service run, trace and warning you see is genuine.
>
> Three parts of the story are staged when `srv1` starts.
>
> The timer is real and enabled, and it fires at 06:00 if `srv1` is running then; so that you don't have to wait, the lab's setup starts `site-report.service` once, and that run stands in for "this morning's" run in the journal.
>
> The old reports were back-dated with `touch -d`, so they look older than 30 days. The home folders hold filler files of set sizes.
>
> `df` reports the VM's disk, which all the containers share, not a disk of `srv1`'s own. `ws1` is there because the module's labs share one network; none of the tickets needs it.

## Concepts for this lab

### A method for every broken script

A script that "suddenly" fails usually fails for one of three reasons:

- it runs somewhere other than where you tested it;
- a value isn't what you think it is at some line;
- the script stops earlier than you think.

The method below finds out which. It is a loop: you go round it until the user's command works.

**Why a method, when guessing is often right?** Guessing is quick when it works. When it doesn't, you have changed something, learned nothing, and perhaps added a second fault on top of the first. A method costs a few minutes every time, and it always leaves you knowing more than before. It also gives you something to write in the ticket. "I changed a few things and it seems fine now" helps nobody the next time it breaks.

```mermaid
flowchart TD
  A["Reproduce it exactly where it fails: same user, same way of starting it"] --> B["Read the error, and the exit status: echo $?"]
  B --> C["Trace it: bash -x script, and read the last lines it ran"]
  C --> D["Ask ShellCheck, and decide which warnings matter here"]
  D --> E["Change one thing, then run the user's command again"]
  E -->|still broken| C
```

**Reproduce it where it fails.** A program inherits its surroundings from whatever started it: the folder it starts in, variables such as `PATH`, the user it runs as, and where its output goes. Together these are its *environment*. A script started by systemd, by cron or by another user doesn't get your shell's environment. So running it at your own prompt is not the same test.

**Why this step comes first.** If you can't make the fault happen, you can't tell whether you have repaired it. All you can say is that it isn't happening *now*, which was also true before you began. It is tempting to skip ahead to the code, because that is the interesting part. Resist it. A failure you can repeat at will is already half solved, since you can test every idea against it.

To run something the way a service does, start the service itself with `systemctl start NAME.service`, then read its journal with `journalctl -u NAME`. The *journal* is systemd's log, where a service's output and systemd's own notes about it are kept.

For a quick experiment, `systemd-run` runs a one-off command as a temporary service.

**Trace it.** A trace is a running commentary: bash prints each command just before it runs it. `bash -x script` turns this on; the option's long name is `xtrace`. Each traced line starts with `+`.

The trace shows the command *after* expansion. Variables are already replaced by their values, and quotes are already removed. So you see the exact words the command really received (bash manual, "The Set Builtin"). A command inside a command substitution `$(...)` runs one level deeper, so its line gets one more `+` (`++`). A line such as `x=$(cmd)` therefore appears twice: first `++ cmd` while the substitution runs, then `+ x=...` with the result.

The trace goes to *standard error* (stderr), the second output stream that programs use for messages, not to normal output. `bash -x script 2> /tmp/trace` keeps it in a file instead of on the screen.

**What a trace is best at.** It shows *which* commands ran, and in what order. A script's text tells you what could happen. A trace tells you what did.

**What it costs.** A trace of a long loop can run to thousands of lines, and it shows everything, private values included. Keep it in a file, look at the end first, and work backwards.

**Ask ShellCheck.** ShellCheck reads a script without running it and warns about constructs that often go wrong. Think of a proofreader who marks risky phrases. Like a proofreader, it can't tell whether the script does what its author meant.

Each warning carries a code such as `SC2086`, and each code has its own page on the ShellCheck wiki. Warnings are leads, not verdicts. Some point straight at a fault, some are only style, and a fault can sit on a line ShellCheck says nothing about.

So read the page behind a code, not only the one-line message. The page shows a broken example beside a working one, and often says when the warning can safely be ignored.

**Change one thing.** Make the smallest fix that removes the cause. Keep the rest of the script as its author wrote it, and run the user's command again. If you change three things at once, you won't know which one mattered.

**Why keep the author's style?** A small repair is easy to check: a colleague can read three changed characters and agree with you. A rewrite has to be trusted as a whole. The old script, for all its faults, has also been running for a month, and it may do something useful that nobody wrote down. If you think it deserves a rewrite, say so in the ticket, and do that as a separate job on another day.

This table is the method as questions, with the tool that answers each:

| Question | Tools |
|---|---|
| did it fail, and how? | `echo $?` right after it; `systemctl status NAME`; `journalctl -u NAME` |
| where was it when it stopped? | `bash -x script; echo $?`, last lines of the trace |
| what did a variable hold at that point? | the trace; or add `echo "DEBUG x=$x" >&2` for a moment |
| what does a service see that I don't? | `systemd-run --wait --pipe sh -c 'pwd; echo $PATH; id -un'` |
| which constructs are risky here? | `shellcheck script` |

The primer, `bash-primer`, explains how bash runs a script, exit statuses and quoting in depth.

**When the method says "not here".** Sometimes you do every step, and the script turns out to be right. That is a result, not a failure. It tells you that the fault lies in what the script was given, or in what somebody expected of it. Write down what you ruled out and how. The next person can then start where you stopped.

## Part 1 — Ticket 1: the timer run fails

### Where to look

"Works when I run it, fails from the timer" means the script is probably fine as text. Something about *how* it is started differs. So start it the way the timer does, and read what systemd recorded:

```bash on:srv1
systemctl start site-report.service; echo $?
systemctl status --no-pager site-report.service
journalctl -u site-report --no-pager
```

| Part of the command | What it does |
|---|---|
| `systemctl start site-report.service` | asks systemd to start the service, exactly as the timer does at 06:00. The unit is `Type=oneshot`, so `systemctl start` waits until the script has finished before it returns (systemd.service(5)) |
| `; echo $?` | then prints the exit status of `systemctl start`: 0 if the service succeeded, non-zero if it failed (systemctl(1)) |
| `systemctl status ... site-report.service` | shows the unit's current state, followed by its most recent lines from the journal |
| `--no-pager` | prints straight to the terminal instead of through a pager such as `less`, so the output doesn't stop and wait for a key |
| `journalctl -u site-report` | shows only the journal messages of the unit `site-report` (`-u` means unit) |

**Reading the output.** In the `systemctl status` output, the `Loaded:` line names the unit file, and the `Active:` line says whether the unit is running, finished cleanly or failed, and since when.

In the `journalctl` output, each line is one message: the date and time, the host name, the program that wrote it with its process ID in brackets, then the message. The script's own error messages are there, because a service's output goes to the journal. So are systemd's notes on when the run started and how it ended.

You'll see at least two runs: the one the lab's setup started, and the one you just started.

Then compare what a service gets with what your shell gets. This card is that comparison, measured on this lab's `srv1`:

```show
title: "Your shell against a systemd service"
text: "Step through what a command inherits when you start it from your shell, and when systemd starts it as a service."
simplifies: "Only four of the settings a service gets are drawn; systemd.exec(5) lists all of them, and a unit file can change each one."
stage:
  nodes:
    you: {at: [40, 60], icon: "⌨", label: "your shell"}
    pid1: {at: [40, 220], icon: "⚙", label: "systemd"}
    cmd: {at: [400, 140], icon: "📄", label: "the command"}
  links:
    - you-cmd
    - pid1-cmd
tables:
  "what the command gets":
    columns: [setting, from your shell, as a service]
    rows: []
simulate:
  - caption: "From your shell, the command is started by your shell itself (fork + exec: the shell makes a copy of itself, and the copy becomes the command). So it inherits your shell's working directory, its PATH, your user and your terminal."
    send: [{from: you, to: cmd, label: "fork + exec", color: "#1c7ed6"}]
    tables: {"what the command gets": {set: [["working directory", "wherever you cd'd", ""], ["PATH", "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin", ""], ["user", "you (root here)", ""], ["output", "your terminal", ""]]}}
  - caption: "A system service starts from systemd, which sets each of these itself, from the unit file or from its defaults. Nothing comes from your shell."
    send: [{from: pid1, to: cmd, label: "service start", color: "#7048e8"}]
    tables: {"what the command gets": {set: [["working directory", "wherever you cd'd", "/ (unless WorkingDirectory= is set)"], ["PATH", "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin", "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin"], ["user", "you (root here)", "root (unless User= is set)"], ["output", "your terminal", "the journal"]]}}
  - caption: "Read the two columns side by side. Wherever they differ, the same line of a script can behave one way at your prompt and another way under the timer. Matching the journal's error to one of these rows is the next step."
```

You can measure the same yourself: `systemd-run --wait --pipe sh -c 'pwd; echo $PATH; id -un'` runs the little command as a temporary service. `--wait` waits for it to finish, and `--pipe` passes its output back to your terminal. Inside the quotes, `pwd` prints the working directory, `echo $PATH` the command search path, and `id -un` the user name. Compare it with the same three commands in your shell after `cd /srv`.

**Predict.** The journal names the line of the script that failed and the file it couldn't open. Which row of the table could make the same line succeed for the web team and fail for the timer?

**Task 1.** Make `site-report` succeed when systemd starts it, writing its four lines to `/srv/reports/sites.txt`. Test it with **Run the morning site report as the timer does**.

**What the check confirms.** It deletes `/srv/reports/sites.txt`, starts the service the way the timer does, and asks systemd for the run's result. It passes when the result is `success` and the file has four lines: the report's heading plus one line for each of the three sites in `/etc/site-report/sites`.

## Part 2 — Ticket 2: archive-old leaves files behind

### Where to look

`cannot stat` is `mv` saying the name it was given doesn't exist. So compare the names `mv` was given with the names on disk. A trace shows exactly that: each `mv` line after expansion, word by word. This card follows one line through bash:

```show
title: "What bash -x shows you"
text: "Step through bash -x on a healthy script: backup-check from the functions-errors lab, given one backup whose name has a space. Each + line is a command after bash has expanded it, just before it runs."
simplifies: "The trace is cut into four steps, and the script's own output is shown last. In a terminal both arrive mixed: the trace goes to standard error (stderr), the output to standard output (stdout). PS4, the text in front of each traced line, is left at its default, a plus sign and a space."
scene: {type: terminal, host: "root@srv1: /srv/backup", prompt: "#", from: "throwaway run, srv1 of bash-scripts-functions-errors (bash 5.2.37), Task 2's backup-check"}
simulate:
  - caption: "The first lines are the script's settings, each printed as it runs. getopts finds no options, so shift 0 removes nothing."
    run:
      cmd: bash -x /usr/local/bin/backup-check "/srv/backup/office-2026-12-12 copy.tar.gz"
      out: |
        + verbose=no
        + dir=/srv/backup
        + getopts vd: opt
        + shift 0
        + [[ 1 -eq 0 ]]
      hl: {"+ [[ 1 -eq 0 ]]": info}
  - caption: "$# became 1 in the test above. Here the function call is shown with its argument in single quotes: the quotes are bash's way of saying this is one word, spaces and all."
    run:
      cmd: ""
      out: |
        + checked=0
        + problems=0
        + for f in "$@"
        + checked=1
        + check_one '/srv/backup/office-2026-12-12 copy.tar.gz'
        + local 'f=/srv/backup/office-2026-12-12 copy.tar.gz'
      hl: {"+ check_one '/srv/backup/office-2026-12-12 copy.tar.gz'": ok}
  - caption: "Inside [[ ]] bash doesn't split words, so the trace shows the name without quotes and the test still sees one file. Each test is false, so the file passes."
    run:
      cmd: ""
      out: |
        + [[ no = yes ]]
        + case $f in
        + [[ ! -e /srv/backup/office-2026-12-12 copy.tar.gz ]]
        + [[ ! -s /srv/backup/office-2026-12-12 copy.tar.gz ]]
        + echo 'OK /srv/backup/office-2026-12-12 copy.tar.gz'
        + echo 'checked 1, problems 0'
        + [[ 0 -gt 0 ]]
      hl: {"+ [[ ! -e /srv/backup/office-2026-12-12 copy.tar.gz ]]": info}
  - caption: "The script's own output is just its two lines. The trace and the command's argument list are the same words, which is why a trace is evidence: compare those words with the names on disk."
    run:
      cmd: ""
      out: |
        OK /srv/backup/office-2026-12-12 copy.tar.gz
        checked 1, problems 0
      hl: {"OK /srv/backup/office-2026-12-12 copy.tar.gz": ok}
```

The script moves files, so work on a copy rather than on bob's folder. The script takes a source and a destination folder as arguments, so you can point it at the copy:

```bash on:srv1
mkdir -p /tmp/t/src /tmp/t/dst
cp -a /srv/reports/old/. /tmp/t/src/
bash -x /usr/local/bin/archive-old /tmp/t/src /tmp/t/dst
shellcheck /usr/local/bin/archive-old
```

| Command | What it does |
|---|---|
| `mkdir -p /tmp/t/src /tmp/t/dst` | makes a source and a destination folder for the experiment; `-p` also makes `/tmp/t` and doesn't complain if they exist |
| `cp -a /srv/reports/old/. /tmp/t/src/` | copies everything in bob's folder into the source folder. `-a` (archive) keeps each file's modification time, so the copies are as old as the originals, and the script judges them the same way. The `/.` at the end copies the folder's contents, not the folder itself |
| `bash -x /usr/local/bin/archive-old /tmp/t/src /tmp/t/dst` | runs the script with tracing on; the two arguments become its source and destination |
| `shellcheck /usr/local/bin/archive-old` | reads the script and prints its warnings, without running it |

The traced run really moves the files it can, out of `/tmp/t/src`. Copy again before a second traced run.

**Predict.** In the trace, find the `mv` lines, and compare the names `mv` received with the names of the files that stayed behind in `/tmp/t/src`. Do they match?

**Task 2.** Make `archive-old` move every file older than 30 days, whatever its name (spaces, two spaces in a row, or a `*` included), and leave newer files where they are. Test it with **Archive the old reports**; the check also tries names you haven't seen.

**What the check confirms.** It builds a folder of its own with four old files and one new one, runs `archive-old` on it, and passes when all four old files have moved and only the new one is left.

## Part 3 — Ticket 3: the count is always zero

### Where to look

The `over:` lines are printed. So the loop runs, the test inside it works, and `count=$((count + 1))` runs twice. Yet the last line says 0. So follow `count`: where it is set, where it changes, and what the final `echo` reads. A trace shows each step, or add a line of your own:

```bash on:srv1
bash -x /usr/local/bin/quota-report 2>&1 | grep -E 'count|over'
shellcheck /usr/local/bin/quota-report
```

| Part of the command | What it does |
|---|---|
| `bash -x /usr/local/bin/quota-report` | runs the report with tracing on |
| `2>&1` | sends standard error (where the trace goes) to the same place as normal output, so the next command receives both |

The rest of the line is a pipe, `|`, which feeds that combined output into `grep -E 'count|over'`. `grep` keeps only the lines containing `count` or `over`; `-E` (extended regular expressions) lets the pattern use `|` to mean "or".

The filtered output mixes the script's own lines (`over: ...`) with trace lines (starting with `+`) that set or change `count`. Read them top to bottom as a story of what `count` held.

ShellCheck matters here. It reads the script's structure, not its output, so it can see things a run doesn't show. This card is what it does, and what you do with its answer:

```show
title: "ShellCheck reads, it doesn't run"
text: "Step through what ShellCheck does with a script, and what you do with its answer."
simplifies: "ShellCheck's parser, its many checks and the severity levels (error, warning, info, style) are drawn as one step."
stage:
  nodes:
    script: {at: [40, 130], icon: "📄", label: "the script"}
    sc: {at: [240, 130], icon: "🔎", label: "shellcheck"}
    out: {at: [440, 40], icon: "🖥", label: "warnings"}
    wiki: {at: [440, 230], icon: "📚", label: "the SC page"}
  links:
    - script-sc
    - sc-out
    - out-wiki
tables:
  "a warning":
    columns: [part, means]
    rows:
      - ["In FILE line N", "where"]
      - ["^-- SCnnnn", "which check, and its page on the wiki"]
      - ["(info) / (warning) / (error)", "the severity ShellCheck gives it"]
simulate:
  - caption: "ShellCheck parses the script as bash would, without running a single command, so it is safe on any script."
    send: [{from: script, to: sc, label: "parse", color: "#1c7ed6"}]
  - caption: "It prints each warning under the line it is about, with a caret pointing at the part and a code."
    send: [{from: sc, to: out, label: "SCnnnn", color: "#e8590c"}]
  - caption: "The code's wiki page explains the problem with an example and a fix. You decide whether that problem is the one in the ticket."
    send: [{from: out, to: wiki, label: "look up", color: "#2b8a3e"}]
```

**Predict.** ShellCheck's notes for this script point at two lines. Read both wiki pages: do they explain what you saw in the trace?

**Task 3.** Make `quota-report` count the home folders it lists, so its last line agrees with the `over:` lines. Test it with **Who is over quota?**

**What the check confirms.** It runs `quota-report`, counts the `over:` lines, and passes when the last line reads `N users over quota` with that same N, and N is the two folders the ticket mentions.

## Part 4 — Ticket 4: the health check stops halfway

### Where to look

There is no error message. So the first evidence is the exit status, and the second is the last thing the script did:

```bash on:srv1
/usr/local/bin/health-check; echo "exit status $?"
bash -x /usr/local/bin/health-check; echo "exit status $?"
shellcheck /usr/local/bin/health-check
```

| Command | What it does |
|---|---|
| `/usr/local/bin/health-check; echo "exit status $?"` | runs the check as the operations team does, then prints its exit status. `$?` holds the status of the command that ran just before: 0 means success, anything else means it failed |
| `bash -x /usr/local/bin/health-check; echo "exit status $?"` | the same run with tracing on, so you see the last commands before it stopped |
| `shellcheck /usr/local/bin/health-check` | the script's warnings, without running it |

Line 3 of the script turns on three shell options, which change what ends a script. The card is what each does (bash manual, "The Set Builtin"):

```show
title: "What set -euo pipefail changes"
text: "Step through the three options in the script's third line, one at a time."
simplifies: "The exceptions to -e are summarized in one line; the bash manual lists them all."
stage:
  nodes:
    script: {at: [40, 130], icon: "📄", label: "the script"}
    cmd: {at: [260, 130], icon: "⚙", label: "a command"}
    stop: {at: [480, 130], icon: "✖", label: "script ends"}
  links:
    - script-cmd
    - cmd-stop
tables:
  "options":
    columns: [option, the script ends when]
    rows: []
simulate:
  - caption: "-e (errexit): when a command returns a non-zero status, the script ends there with that status, silently, except in a test (if, while, until), in a && or || list before its last command, or after !."
    send: [{from: cmd, to: stop, label: "status ≠ 0", color: "#c92a2a"}]
    tables: {"options": {set: [["-e", "a command returns non-zero, outside a test or a && / || list"]]}}
  - caption: "-u (nounset): using a variable that was never set is an error, instead of quietly giving an empty word."
    tables: {"options": {set: [["-u", "a variable that was never set is expanded"]]}}
  - caption: "-o pipefail: a pipeline's status is the last non-zero status in it, not just the last command's, so -e sees a failure anywhere in a pipe."
    tables: {"options": {set: [["-o pipefail", "with -e, any command of a pipeline fails"]]}}
  - caption: "All three together: the script ends at the first command that returns non-zero outside those exceptions, or at the first unset variable. -e adds no message of its own, so the exit status (echo $?) and the last lines of the trace are your evidence."
```

**Predict.** Read the last few lines of the trace, not only the very last one. Which program ran last before bash stopped, and what status could it have returned? A program's manual page says what each of its exit statuses means, usually in a section on exit status.

**Task 4.** Make `health-check` run to the end, print `app errors today: 0` for today's log, and exit 0, keeping its shell options. Test it with **Morning health check**. The `disk:` line shows how full the disk of the virtual machine (VM) that runs the labs is, so your percentage will differ.

**What the check confirms.** It runs `health-check` and passes when the output has the line `app errors today: 0`, the last line is `done`, and the exit status is 0.

## Summary

- Work every broken script with the same loop: reproduce, trace, read what the tools say, change one thing, and confirm with the user's own command.
- Reproduce the failure where it happens. A program inherits its folder, search path, user and output from whatever started it, so your own prompt is not the same test.
- The exit status and the journal tell you whether and how a run failed, even when nobody was watching it.
- A trace shows each command after expansion, so it shows the exact words the command received and the last command that ran.
- ShellCheck's warnings are leads, not verdicts. Read the wiki page behind a code before you decide whether it matters.
- Make the smallest change that removes the cause. If you change three things at once, you won't know which one mattered.
- Finding that a script is right is also a result. Write down what you ruled out and how.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Environment | What a program inherits from whatever started it: folder, variables, user and output | A method for every broken script |
| Reproduce | Make the failure happen again, in the same conditions | A method for every broken script |
| Trace | Bash printing each command, after expansion, just before running it | A method for every broken script |
| Standard error | The second output stream, used for messages and for the trace | A method for every broken script |
| Journal | systemd's log of a service's output and of its runs | A method for every broken script |
| ShellCheck code | The number of a warning, which leads to its page on the wiki | A method for every broken script |
| Oneshot service | A service that systemd waits for until its program has finished | Part 1 |

## Verify

```console
labctl check bash-troubleshooting
```

Each check runs the user's own command and looks at what they would see. Ticket 2's check runs `archive-old` on a folder of its own, with names you haven't seen.

## Security lens

- A script run by root from a timer does whatever its text says, with root's power and nobody watching. Read and ShellCheck a script before you schedule it, and again after every change.
- A service doesn't have to run as root: `User=` in the unit file runs the script as an ordinary account, so a bug in it can only touch what that account may touch.
- `bash -x` prints every expanded value, passwords and tokens included. Don't paste a trace into a ticket or chat without reading it first, and never leave `set -x` in a script that handles secrets.
- ShellCheck is safe to run on a script you don't trust, because it doesn't execute it; `bash -x` does execute it.

## Further consideration

1. A scheduled script that fails writes to the journal, and nobody reads it until a user complains. How would you make a failure reach a person the same morning?
2. Each ticket was found by a user. Which of the four would a test run before the script went into service have caught, and what would that test have needed to include?

## Reference

- GNU Bash manual, "The Set Builtin": `-x` (trace after expansion, PS4), `-e` and its exceptions, `-u`, `-o pipefail`. https://www.gnu.org/software/bash/manual/bash.html#The-Set-Builtin
- GNU Bash manual, "Word Splitting" and "Filename Expansion": what happens to an unquoted expansion. https://www.gnu.org/software/bash/manual/bash.html#Word-Splitting
- GNU Bash manual, "Pipelines" and "Lists of Commands": how bash runs commands joined by `|`, `;`, `&&` and `||`. https://www.gnu.org/software/bash/manual/bash.html#Pipelines
- systemctl(1): `start`, `status` (state followed by recent journal lines), `--no-pager`, and its exit status. https://www.freedesktop.org/software/systemd/man/latest/systemctl.html
- systemd.service(5): `Type=oneshot`, a service the start job waits for until its process exits. https://www.freedesktop.org/software/systemd/man/latest/systemd.service.html
- systemd.exec(5): `WorkingDirectory=`, `User=`, `StandardOutput=` and their defaults for system services, and the fixed `PATH` of the system manager. https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html
- systemd-run(1): `--wait`, `--pipe`, running a command as a transient service. https://www.freedesktop.org/software/systemd/man/latest/systemd-run.html
- journalctl(1): `-u` to read one unit's messages, and the default short output format, one line per entry. https://www.freedesktop.org/software/systemd/man/latest/journalctl.html
- GNU Coreutils manual, "cp invocation": `-a` (archive, keeps timestamps). https://www.gnu.org/software/coreutils/manual/html_node/cp-invocation.html
- grep(1): `-E` (extended regular expressions), used in Part 3. https://man7.org/linux/man-pages/man1/grep.1.html
- ShellCheck 0.10.0 (Debian 13), shellcheck(1) and its wiki pages for each code (the codes that appear in this lab are in ShellCheck's own output). https://www.shellcheck.net/wiki/
- Measured on this lab's `srv1` (GNU Bash 5.2.37, systemd 257): the journal lines, the traces, ShellCheck's output, and the shell-against-service table.
- [S. R. Bourne, "UNIX Time-Sharing System: The UNIX Shell"](https://archive.org/details/bstj57-6-1971): the two tracing options and what each is good for (Introduction)
