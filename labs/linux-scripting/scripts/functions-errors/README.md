# Functions and errors: local, set -euo pipefail and trap

## Introduction

**What this lab is about, and the problem it solves.** A script that works at the keyboard can still fail badly when nobody is watching. As it grows it turns into one long block that is hard to read and change, and after a failed command the shell simply goes on to the next one. Functions give each job a name, strict mode makes the script stop when something fails, and a trap cleans up however the script ends.

**The story so far.** The primer `bash-primer` tells how Stephen Bourne's shell made a file of commands into a program, and `bash-scripts-conditions` how it decides on exit statuses. Bourne's paper already had the flag that stops a script on an error; Concepts below tells that part.

**Why functions with their own variables.** David Korn, who wrote the KornShell at Bell Laboratories, lists functions with automatic variables (variables that exist only while the function runs) among what a good scripting language needs, because real applications are likely to be large ([Korn, ksh paper](https://www.usenix.org/publications/library/proceedings/vhll/full_papers/korn.ksh.a)). Bash's `local`, taught in Part 1, gives a function such variables.

**Where this lab fits.** This is lab 3 of a series of five: conditions (lab 1), arguments and loops (lab 2), functions and errors (lab 3), expansions and arrays (lab 4) and automation (lab 5). The text refers to them by these numbers. It follows `bash-scripts-input-loops`; the next lab is `bash-scripts-expansions`.

## Before you start

- `bash-primer`: what a script is, exit statuses and why a script is its own process.
- `bash-scripts-input-loops`: `getopts`, `"$@"`, `set --` and the backup loop.
- `bash-scripts-conditions`: exit statuses, `[[ ]]`, `&&` and `||`.
- `shell-text-streams`: `>>`, `2>` and `/dev/null`.

## Scenario

`backup-check` now checks every backup in `/srv/backup`. It has three problems. It has grown into one long loop. It carries on after anything goes wrong. And the office wants its result saved to a report file.

In this lab you fix all three. You split the script into functions, make it stop on errors it didn't expect, and give it a temporary file that is cleaned up however the script ends. The next lab adds expansions and arrays; the last one runs a check like this from a timer.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

The lab starts with lab 2's scripts: `backup-check [-v] [-d DIR] [FILE...]` and `user-report`. Open a terminal on `srv1`; you are `root`.

**What's real here.** Both nodes are containers: small Linux systems that share one virtual machine. Nothing in this lab depends on that. bash, `mktemp`, `mv` and `kill` behave exactly as on any Debian 13 server. Three things stand in for real life:

- **The backups.** The files in `/srv/backup` are tiny archives made when the lab starts, named after the days before that start. So your file names, dates and the random temporary name will differ from the outputs printed here, which were measured when the lab was written (the `ls -l` line in Part 4 shows 15 December). The pattern of the results is the same: three good files and one empty one.
- **The demo scripts.** The three scripts in `/srv/demo` are a few lines each, written to show one `set -e` rule at a time. `false` plays the part of a command that failed.
- **The cards.** The animated cards are drawings of what bash does inside, not recordings. They slow down steps that take microseconds.

## Concepts for this lab

### A function is a command you define

A function gives a name to a few lines of a script, so you can run them by that name. `name() { commands; }` defines one. From then on `name` works like a command:

- it takes arguments, which it sees as its own `$1`, `$2` and `$#` while it runs;
- it ends with an exit status, like any program.

A function runs in the same shell as its caller. No new process starts (the primer, `bash-primer`, shows that a *script* does get one). So a function can read and change the script's variables. That is convenient, and it is also the trap that `local` fixes in Part 1.

**Why functions share everything.** An early draft of the Portable Operating System Interface (POSIX) standard made functions behave like miniature scripts, with their own private options and traps. Others objected that a function is a convenient way to group commands that run right *here*, and that anyone who wants separation can already write a separate script. That view won, partly because nearly every existing shell worked that way ([POSIX Rationale, C.2.9.5](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)). What you gain is speed and easy sharing. What you pay is that a function can quietly change something its caller was relying on.

A function has two ways to give something back, and they are not the same thing:

| Channel | Set with | Read with | Holds |
|---|---|---|---|
| return status | `return N` (0–255) | `$?`, `if`, `&&`, `\|\|` | success or a kind of failure |
| output | `echo`, `printf` | `$(name …)` (command substitution, lab 4) | any text |

Think of a colleague you send to check a shelf. The thumbs up or down is the status. The note they hand you is the output.

**Why two channels.** One is for the program that called, the other for whoever wants the details. If the only answer were text, every caller would have to read and interpret a sentence to learn whether things went well. If the only answer were a number, a function could never return a file name. Keeping them apart lets the same function serve an if statement and a report.

### The exit statuses you will meet

A **signal** is a short notice the kernel delivers to a process. Two matter here: SIGTERM (the terminate signal, number 15) asks a process to stop, and SIGKILL (the kill signal, number 9) ends it at once (signal(7)). The `kill` command sends them.

| Status | Means | Measured on `srv1` |
|---|---|---|
| 0 | success | |
| 1, 2 | a failure the program chose to report (lab 1: 1 problem, 2 misuse) | |
| 126 | the file was found but couldn't be run | `/etc/hostname` as a command |
| 127 | command not found | `nosuchcmd` |
| 128 + n | killed by signal n | `kill -TERM` (15): 143; `kill -KILL` (9): 137 |

So 143 means "killed by SIGTERM": 128 + 15. A status is one byte, so `exit 300` and `return 300` give 300 minus 256. The bash manual, "Exit Status", lists 126, 127 and 128+n. The primer's table of exit codes has more examples.

**Why a signal shows up as a number at all.** A process killed by a signal never reaches its own exit, so it has no chance to choose a status, and the shell must report *something*. The POSIX Rationale describes the scheme as what shells have historically done, 128 plus the signal number, and admits its weakness: a program may also exit with a number in the same range. Why 128 was chosen is this lesson's reading: it sits above the small numbers programs usually pick ([POSIX Rationale, C.2.8.2](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)).

### Strict mode in one line

Many scripts start with `set -euo pipefail`. `set` changes how the running shell behaves. Each option turns on one rule (bash manual, "The Set Builtin"):

| Option | Rule | Without it |
|---|---|---|
| `-e` (errexit) | exit as soon as a command fails | the script carries on after the failure |
| `-u` (nounset) | an unset variable is an error, and the script exits | `$tpyo` silently expands to nothing |
| `-o pipefail` | a pipeline fails if any part fails | only the last part's status counts |

`-e` and `-u` are written together as `-eu`, and `-o pipefail` follows. Part 3 measures where these help and where they quietly don't.

**Why the shell isn't strict from the start.** After a failed command the shell simply goes on to the next one, and Bourne's 1978 paper already describes the -e flag, which makes the shell terminate if any error is detected ([Bourne 1978](https://archive.org/details/bstj57-6-1971)). The paper gives no reason for the default; this lesson's reading is that the shell was built for someone at a keyboard, who wants the next prompt after a failure, not a closed session.

A script inherits the keyboard's manners unless you say otherwise. That is why the strict line goes at the top.

**Why each option exists.** The purpose of -u, says the POSIX standard, is finding spelling mistakes in variable names and uses of unset positional parameters ([POSIX, Shell Command Language](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html)).

The pipeline option answers a longer argument. It was suggested that a pipeline should fail if any part of it fails. The standard's authors kept the last command's status, because that was historical practice and applications would break if it changed. An option that you turn on yourself was the later answer ([POSIX Rationale, C.2.9.2](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)).

## Part 1 — Functions, `local` and the return status

### The idea

A function lets you name a piece of logic ("check one file") and use it from several places. Its return status says "this went well" or not, exactly like a program's exit status. Its output is for anything it has to say.

Mixing the two up is a classic mistake. `return "OK"` is an error, because a status is a number. And a status cannot carry a file name.

### How `local` works

Without `local`, a variable set inside a function is the script's variable. So a helper that uses `f` as its loop variable overwrites the caller's `f`.

`local f=$1` makes a new `f` that exists only while the function runs (and in functions it calls). When the function returns, the caller's `f`, if it had one, is back (bash manual, "Shell Functions").

The POSIX standard has no local command. Bash has local, so a script that starts with the bash line may use it freely. A script for plain sh can't count on it.

<details class="deeper"><summary>Going deeper: why local isn't in the standard</summary>

The POSIX authors considered a local command and left it out: it didn't fit their simple picture of functions, and some opposed adding a command with no history behind it. They did ask shells to keep the name reserved in case it is adopted one day ([POSIX Rationale, C.2.9.5](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)). The same POSIX passage names typeset as the KornShell's word for local variables.

</details>

**What forgetting it looks like.** The symptom is confusing, because the function itself works. The *caller* misbehaves: its loop skips files, or its messages name the wrong one, starting right after a call to some helper. If a variable changes when no nearby line changes it, look for a function that uses the same name.

One measured trap belongs here. `local x=$(false)` exits 0, even though `false` failed. The status you get is that of `local` itself, which succeeded. When the status matters, declare first and assign on a second command: `local x; x=$(false)`.

The card follows one call, `out=$(greet alice)`, for a function `greet` that prints a line and returns 3.

```show
title: "A function call: arguments in, status and output out"
text: "Step through out=$(greet alice) for a function that prints a line and returns 3. A function hands back two things: its output (any text) and its return status (one number)."
simplifies: "$( ) really runs the function in a subshell, a copy of the shell, to capture its output; the card leaves that copy out and draws the output and the status as two messages."
scene:
  type: ladder
  from: "bash-scripts-functions-errors README run (bash 5.2 on srv1)"
  parties: [{script: the script}, {greet: "greet()"}]
simulate:
  - caption: "The script calls greet alice. While greet runs, its $1 is alice and $# is 1; the script's own $1 is set aside, not changed."
    send:
      - from: script
        to: greet
        label: greet alice
        pdu: {proto: function call, "$1": alice, "$#": "1"}
  - caption: "greet runs echo \"a line of output\". Inside $( ), its standard output (stdout) is captured into $out instead of printed."
    send:
      - from: greet
        to: script
        label: "output: a line of output"
        pdu: {proto: stdout (into $out), text: a line of output}
  - caption: "return 3 ends the function with status 3. That is all a status can be: one number from 0 to 255."
    send:
      - from: greet
        to: script
        label: "return status 3"
        pdu: {proto: "return status (into $?)", status: "3"}
  - caption: "Back in the script, greet's $1 and $# are gone. $out holds the text and $? holds 3. Measured: status 3 output [a line of output]."
    mark: {script: {text: "$? = 3, $out set", tone: warn}}
```

**Predict.** A status is one byte. What does `$?` show after a function runs `return 300`?

**Task 1.** Measure it and write the number into `/root/answers/return-300`:

```bash on:srv1
f() { return 300; }
f; echo "status $?"
```

Type your answer line yourself, your answer in place of `STATUS`: `echo STATUS > /root/answers/return-300`

| Line | What it does |
|---|---|
| `f() { return 300; }` | defines a function `f` in your terminal's shell; on one line, the `;` before `}` is required |
| `f; echo "status $?"` | calls `f`, then prints `$?`, the status of the command just before; `$?` changes after every command, so read it on the very next one |
| `echo STATUS > /root/answers/return-300` | the answer line you type: writes the answer file, with your number in place of `STATUS` |

### What happened

`$?` was 44. 300 does not fit in one byte, which holds 0 to 255. Only the remainder after dividing by 256 survives: 300 − 256 = 44. `exit 300` gives 44 too (measured). There was no error and no warning.

So a status is for "which kind of outcome", with small numbers you define. Anything bigger, such as a count or a size, belongs in the output. That is why the next Part's `backup-check` prints its count of problems instead of returning it.

**The worst case is 256.** A remainder of 0 means "success". So a function that returns its count of failures would announce that all is well after exactly 256 of them. The POSIX Rationale warns against using counts as exit values for this reason, and calls the wrapping unfortunate but required by history ([POSIX Rationale, C.2.8.2](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)).

```quiz
question: "A function runs local f=$1. The caller's loop also uses f. What is the caller's f after the function returns?"
choices:
  - text: "Unchanged: local made a separate f that went away when the function returned"
    correct: true
    why: "local creates a variable visible only to the function and the functions it calls."
  - text: "Whatever the function set it to"
    why: "That is what happens without local: functions share the script's variables."
  - text: "Empty, because local unsets the outer f"
    why: "The outer value is only hidden while the function runs, and is back afterwards."
```

## Part 2 — `backup-check` in functions

### The idea

The loop body of `backup-check` decides, for one file, whether it is usable. That is a job for a function: `check_one FILE` prints one line and returns 0 or 1. The loop then only counts. A second function, `usage`, puts the usage message in one place.

**What this buys you in a year's time.** When someone asks for a new rule, such as "a backup under one kilobyte is suspicious", there is one place to put it, and one place to test it. The price is a little indirection: a reader must jump to the function to see what the loop does. A good name, such as the one here, means that most readers never need to jump.

The script can now end with a summary, `checked 4, problems 1`. That is the line a person or a monitoring tool reads first.

`return 1` replaces lab 2's `status=1; continue`. The function stops at its first verdict. The caller decides what a failure means, here by counting it: `check_one "$f" || problems=$((problems + 1))`.

`||` runs the right-hand side only when `check_one` returned something other than 0.

```show
title: "The loop counts what check_one returns"
text: "Step through the main loop over the four backups in /srv/backup, in the order the glob sorts them."
simplifies: "check_one's tests (the name pattern, -e and -s) are drawn as one box; the card shows only the line it prints and whether it returned 0 or 1. Dates are the ones measured when the lab was written."
stage:
  nodes:
    loop: {at: [40, 130], icon: "🔁", label: "for f in \"$@\""}
    fn: {at: [300, 40], icon: "⚙", label: "check_one"}
    term: {at: [560, 130], icon: "🖥", label: "output"}
  links:
    - loop-fn
    - fn-term
    - {loop-term: summary}
tables:
  "counters":
    columns: [name, value]
    rows:
      - [checked, "0"]
      - [problems, "0"]
simulate:
  - caption: "The first file is the one with a space in its name. It is good: check_one prints OK, its last command (echo) succeeds, so it returns 0 and || does nothing."
    send: [{from: loop, to: fn, label: "office-…-06 copy.tar.gz", color: "#1c7ed6"}, {from: fn, to: term, label: "OK …", color: "#2b8a3e", at: 0.7}]
    tables: {"counters": {set: [[checked, "1"]]}}
  - caption: "The second file is good too, so checked goes up and problems stays 0."
    send: [{from: loop, to: fn, label: "office-…-12.tar.gz", color: "#1c7ed6"}, {from: fn, to: term, label: "OK …", color: "#2b8a3e", at: 0.7}]
    tables: {"counters": {set: [[checked, "2"]]}}
  - caption: "The third file is empty: check_one prints EMPTY and runs return 1, so || adds one to problems."
    send: [{from: loop, to: fn, label: "office-…-13.tar.gz", color: "#1c7ed6"}, {from: fn, to: term, label: "EMPTY …", color: "#c92a2a", at: 0.7}]
    tables: {"counters": {set: [[checked, "3"], [problems, "1"]]}}
  - caption: "The last file is good. The loop is done, so the script prints checked 4, problems 1 and exits 1, because problems is not 0."
    send: [{from: loop, to: fn, label: "office-…-14.tar.gz", color: "#1c7ed6"}, {from: fn, to: term, label: "OK …", color: "#2b8a3e", at: 0.5}, {from: loop, to: term, label: "checked 4, problems 1", color: "#e8590c", at: 0.9}]
    tables: {"counters": {set: [[checked, "4"]]}}
```

**Predict.** `check_one` has no `return 0` at the end. Why does it still return 0 for a good file?

**Task 2.** Replace `backup-check` with this version and run it:

```bash on:srv1
cat > /usr/local/bin/backup-check <<'EOF'
#!/bin/bash
# backup-check: say whether backup files look usable.
# usage: backup-check [-v] [-d DIR] [FILE...]   (no FILE: every backup in DIR)
verbose=no
dir=/srv/backup

usage() {
  echo "usage: backup-check [-v] [-d DIR] [FILE...]" >&2
  exit 2
}

# check_one FILE: print one line about FILE; return 0 if it looks usable, 1 if not
check_one() {
  local f=$1
  if [[ $verbose = yes ]]; then echo "checking $f"; fi
  case $f in
    *.tar.gz | *.tgz | *.tar.zst) ;;
    *) echo "NOT A BACKUP $f"; return 1 ;;
  esac
  if [[ ! -e $f ]]; then
    echo "MISSING $f"; return 1
  elif [[ ! -s $f ]]; then
    echo "EMPTY $f"; return 1
  fi
  echo "OK $f"
}

while getopts vd: opt; do
  case $opt in
    v) verbose=yes ;;
    d) dir=$OPTARG ;;
    *) usage ;;
  esac
done
shift $((OPTIND - 1))

if [[ $# -eq 0 ]]; then
  shopt -s nullglob
  set -- "$dir"/*.tar.gz "$dir"/*.tgz "$dir"/*.tar.zst
  shopt -u nullglob
  if [[ $# -eq 0 ]]; then echo "NO BACKUPS in $dir"; exit 1; fi
fi

checked=0
problems=0
for f in "$@"; do
  checked=$((checked + 1))
  check_one "$f" || problems=$((problems + 1))
done
echo "checked $checked, problems $problems"
if [[ $problems -gt 0 ]]; then exit 1; fi
EOF
backup-check; echo "exit $?"
```

The `cat > … <<'EOF'` line writes everything up to the line `EOF` into the file, exactly as typed. The quotes around `EOF` stop bash from expanding `$f` and friends while it writes (a here-document, from `shell-text-streams`). What changed from lab 2:

| Lines | What they do |
|---|---|
| `usage() { … exit 2; }` | prints the usage line on standard error (`>&2`) and ends the script with status 2, "misuse" |
| `check_one() { … }` | the old loop body. `local f=$1` takes the file name; each verdict prints one line, and the bad ones `return 1` |
| `*) usage ;;` | an unknown option now calls the function instead of repeating the message |
| `check_one "$f" \|\| problems=$((problems + 1))` | the loop counts failures instead of deciding about each file |
| `echo "checked $checked, problems $problems"` | the summary line |
| `if [[ $problems -gt 0 ]]; then exit 1; fi` | the script's own status: 1 if anything was wrong |

The `getopts` loop, `shift` and the `nullglob` block are lab 2's, unchanged. The last line, `backup-check; echo "exit $?"`, runs the new script and prints its exit status.

### What happened

```text
OK /srv/backup/office-2026-12-06 copy.tar.gz
OK /srv/backup/office-2026-12-12.tar.gz
EMPTY /srv/backup/office-2026-12-13.tar.gz
OK /srv/backup/office-2026-12-14.tar.gz
checked 4, problems 1
exit 1
```

Read it top to bottom. Each of the first four lines came from one call of `check_one`: three `OK` and one `EMPTY`. The summary adds them up: 4 checked, 1 problem. Because problems was not 0, the script exited 1, so a caller that tests `backup-check`'s status learns that something is wrong without reading the text.

A function without `return` ends with the status of the last command it ran. In `check_one` that is `echo "OK $f"`, which succeeded, so a good file returns 0. That answers the Predict.

The `usage` function calls `exit`, not `return`. `exit` inside a function ends the whole script, because the function runs in the script's own shell.

The functions exist only inside the script. Your terminal's shell has never heard of `check_one`.

<details class="deeper"><summary>Going deeper: why the verbose test uses if</summary>

The verbose test is written as `if …; then …; fi` instead of `[[ … ]] && echo`. That is a safe habit. If a `[[ … ]] && echo` line ever ends up as a function's last command, a false test makes the function return 1. With `set -e` (next part) that is exactly the kind of accident that bites.

</details>

```quiz
question: "A function has one line that runs exit 2, and another that runs return 1. What is the difference?"
choices:
  - text: "exit 2 ends the whole script with status 2; return 1 ends only the function, and the script carries on"
    correct: true
    why: "A function runs in the script's own shell, so exit there exits that shell."
  - text: "None: both end the function"
    why: "exit ends the shell the function runs in, which is the script itself."
  - text: "return 1 also ends the script, because 1 is a failure"
    why: "A failed status only ends the script if set -e is on and the call is not tested by ||, if or &&."
```

## Part 3 — `set -euo pipefail`: what it catches, and what it doesn't

### The idea

Without strict mode a script is an optimist. If `cd /srv/backup` fails, the commands after it run anyway, in the wrong folder. `set -e` stops that: the script exits at the failed command.

But `set -e` is not "stop on any failure". The bash manual, "The Set Builtin", lists the places where a failure is ignored. They are all places where the failure is *being tested*, so bash assumes the script will deal with it:

| Where the command fails | Example |
|---|---|
| the condition of `if`, `while` or `until` | `if cp a b; then …` |
| any part of an `&&` or `\|\|` list except the last | `cd /nope && rm old` |
| any command of a pipeline except the last, unless `pipefail` is on | `grep x /nope \| sort` |
| after `!` | `! grep -q x file` |
| **anything a function runs while the function itself is being tested** | `if copy_backup; then …` |

The last row is the one that surprises people, and Task 3 measures it.

**Why the exceptions have to exist.** Consider a line that searches a file and acts on the answer. "Not found" is a failing status, and it is also a perfectly good answer. If the script died there, you couldn't ask a question at all. So the shell must tell "failed" from "answered no", and it does so by looking at *where* the command stands. The rule is reasonable for each single line. It becomes a trap only when the line is a call to a long function.

**Why it can't easily be changed.** The standard says its description is meant to match the way the 1988 KornShell behaved ([POSIX, Shell Command Language](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html)). The standard doesn't say why it fixed that behavior. This lesson's reading is that scripts written since would break if a shell stopped in new places. Either way, the rule is likely to surprise your successors too, which is a good reason to leave a comment beside any function whose failure matters.

### See it

`srv1` has three short demos in `/srv/demo`, each with `set -e` at the top. `strict-and.sh` runs `false && echo "never printed"`. `strict-pipe.sh` runs `grep alice /etc/no-such-file | sort`. Each then prints `reached the end`.

```bash on:srv1
cat /srv/demo/strict-and.sh /srv/demo/strict-pipe.sh
bash /srv/demo/strict-and.sh; echo "exit $?"
bash /srv/demo/strict-pipe.sh; echo "exit $?"
bash -o pipefail /srv/demo/strict-pipe.sh; echo "exit $?"
```

| Command | What it does |
|---|---|
| `cat FILE FILE` | prints both scripts, so you can read them first |
| `bash FILE; echo "exit $?"` | runs a script in a new bash, then prints its exit status |
| `bash -o pipefail FILE` | the same, with `pipefail` on from the start, as if the script began with `set -o pipefail` |

Measured, after the two listings:

```text
reached the end
exit 0
grep: /etc/no-such-file: No such file or directory
reached the end
exit 0
grep: /etc/no-such-file: No such file or directory
exit 2
```

**Reading it, run by run:**

1. `strict-and.sh`: `false` failed in the left part of an `&&` list, so `set -e` let it pass. The script reached the end and exited 0.
2. `strict-pipe.sh`: `grep` failed (status 2: the file doesn't exist) and printed its error. But the pipeline's status was `sort`'s, 0, so `set -e` saw no failure.
3. The same with `pipefail`: the pipeline took grep's 2, `set -e` stopped the script there, and the script's status was 2. `reached the end` never printed.

`set -u` was measured too: it stopped a script at `echo "value: $undefined"` with `unbound variable` and exit 1. When an empty value really is fine, `${undefined:-none}` (lab 4) says so.

**Predict.** `strict-if.sh` also has `set -e`. Its function `copy_backup` fails at its first line, and the script calls it as an `if` condition. Will the script stop there? If not, what will it print? Answer before you step through the card.

```show
title: "set -e asks one question before it exits"
text: "Step through strict-if.sh: a function that fails, called as an if condition."
simplifies: "The real rule has a few more cases (until, !, and every part of a pipeline but the last); the card follows this one script."
stage:
  nodes:
    if: {at: [40, 130], icon: "❓", label: "if copy_backup"}
    fn: {at: [280, 130], icon: "⚙", label: "copy_backup()"}
    rule: {at: [520, 40], icon: "🛑", label: "set -e"}
    out: {at: [520, 220], icon: "📝", label: "output"}
  links:
    - if-fn
    - fn-rule
    - fn-out
tables:
  "set -e decides":
    columns: [command, failed, "being tested?", result]
    rows: []
simulate:
  - caption: "if runs copy_backup as its condition. From now until the function returns, every command it runs is part of a tested condition."
    send: [{from: if, to: fn, label: "call (tested)", color: "#1c7ed6"}]
  - caption: "false fails. Before exiting, set -e asks: is this being tested? Yes, it runs inside an if condition, so the failure is ignored and the function goes on."
    send: [{from: fn, to: rule, label: "false: 1", color: "#c92a2a"}]
    tables: {"set -e decides": {set: [["false", "yes", "yes, in if", "ignored"]]}}
    ports: {rule:fn: {text: "ignored", tone: warn}}
  - caption: "The function's next line, an echo, runs and succeeds, so the function returns 0, the status of its last command."
    send: [{from: fn, to: out, label: "copy_backup carried on…", color: "#e8590c"}]
  - caption: "if sees 0 and runs its then branch, as if the copy had worked. What that branch prints is the line you will measure in Task 3."
    send: [{from: fn, to: if, label: "status 0", color: "#2b8a3e"}]
    ports: {if:fn: {text: "then runs", tone: bad}}
```

**Task 3.** Run it, and write its second line of output into `/root/answers/strict-if`:

```bash on:srv1
cat /srv/demo/strict-if.sh
bash /srv/demo/strict-if.sh; echo "exit $?"
echo "SECOND LINE" > /root/answers/strict-if
```

`cat` shows the script; `bash … ; echo "exit $?"` runs it and prints its status. The last line is a placeholder: replace `SECOND LINE` (keep the quotes) with the second line the script printed, exactly, before you run it. If the paste button already ran it, run it again with the right text.

### What happened

```text
copy_backup carried on after the failure
if: the copy worked
reached the end
exit 0
```

The failed copy was reported as a success. Step by step:

1. `if` called `copy_backup` as its condition, so `set -e` was switched off for the whole body of the function.
2. `false` failed, and the failure was ignored.
3. The `echo` after it ran (line 1 of the output), and its 0 became the function's status.
4. `if` saw 0 and printed `if: the copy worked` (line 2), and the script carried on to the end with status 0.

The same happens with `copy_backup || echo failed` or `copy_backup && …`: any tested call switches `set -e` off inside the function.

The lesson: `set -e` is a safety net for the errors you didn't think of. It does not replace checking the ones you did. A function whose failure matters should `return 1` itself, as `check_one` does. Then it works the same whether or not it is being tested.

<details class="deeper"><summary>Going deeper: two more set -e surprises</summary>

`((n++))` with `n=0` has the status 1, because the expression's value before the increment is 0, so a script with `set -e` stops on it (measured: exit 1, `survived` not printed). Write `n=$((n + 1))` instead. And `local x=$(cmd)` hides `cmd`'s failure from `set -e`, as Part 1 measured.

</details>

```quiz
question: "A script has set -e. Which failure does NOT stop it?"
choices:
  - text: "cd /nope && rm -rf old, when cd fails"
    correct: true
    why: "A failure in an && list, other than its last command, is ignored by set -e; here rm doesn't run either, so this one is safe."
  - text: "cd /nope on a line of its own"
    why: "A plain command that fails, untested, is exactly what set -e exits on."
  - text: "grep x /nope | sort, with set -o pipefail on"
    why: "With pipefail the pipeline's status is grep's failure, so set -e exits."
```

## Part 4 — `trap … EXIT` and `mktemp`: cleaning up however it ends

### The idea

The report should appear complete or not at all. A monitoring tool that reads `/var/lib/srvcheck/backups.txt` while it is half written sees a wrong answer.

The usual way is to write into a temporary file and `mv` it into place at the end. `mv` within one file system just renames the file, in one step, so readers see the old file or the new one, never half of one (rename(2)).

**What "in one step" buys.** Think of changing a sign on a shop door. You can paint over the old one while customers try to read it, or you can paint a new sign in the back room and swap the two. For a rename, the standard requires the action to be atomic, a word that means it can't be seen half done ([POSIX rename](https://pubs.opengroup.org/onlinepubs/9799919799/functions/rename.html)).

Linux's manual adds that, when the new name already exists, there is no moment at which another program looking for the name finds it missing ([rename(2)](https://man7.org/linux/man-pages/man2/rename.2.html)). This holds only when both names are on the same file system, as the fold below explains. You need no lock, and readers need not know that anything happened.

That leaves a new problem: a temporary file left behind every time the script fails. This Part solves both.

### How it works

**`mktemp` makes the temporary file.** `mktemp /tmp/backup-check.XXXXXX` creates a new empty file, with the `X`s replaced by random characters. The file is readable only by its owner (mode 600), and `mktemp` prints its name (mktemp(1)). So `tmp=$(mktemp /tmp/backup-check.XXXXXX)` creates the file and keeps its name in `$tmp`.

Why not a fixed name like `/tmp/report.tmp`? Anyone can create files in `/tmp`. Another user could create that name first, as a link to a file of yours, and your script would write through the link.

**The race behind the rule.** Early Unix had a routine that only *chose* an unused name and left the creating to you. Between choosing and creating there is a short gap, and an attacker who wins that race can put a file or a link of their own in the way. The later version closes the gap by choosing and creating as a single action ([OpenBSD mktemp(3)](https://man.openbsd.org/mktemp.3)). The command you use here gives scripts the same protection ([OpenBSD mktemp(1)](https://man.openbsd.org/mktemp.1)).

<details class="deeper"><summary>Going deeper: where the mktemp command came from</summary>

The mktemp command first appeared in OpenBSD 2.1 ([OpenBSD mktemp(1)](https://man.openbsd.org/mktemp.1)).

</details>

**`trap` cleans up.** `trap 'commands' EXIT` tells bash to run the commands when the shell exits. Measured, that covers every way out bash can see:

- reaching the end of the script;
- `exit`;
- `set -e` stopping the script;
- a signal bash can catch: after `kill -TERM`, the trap ran.

Nothing runs after `kill -KILL` (SIGKILL, signal 9), which no process can catch. Measured, the file was left behind.

**Why trap exists, and why one signal is out of reach.** Cleaning up was the point from the beginning: Bourne's paper says trap is for tidying up, such as removing temporary files, and its example does exactly that ([Bourne 1978](https://archive.org/details/bstj57-6-1971)). The kill signal is the exception: no process can catch, block or ignore it ([signal(7)](https://man7.org/linux/man-pages/man7/signal.7.html)).

The manual states the rule without a reason. This lesson's own reading is that an administrator needs one way to end a program that ignores everything else. The practical lesson is to send the polite signal first. It gives scripts a chance to clean up, and the other one doesn't.

The single quotes matter: `$tmp` is expanded when the trap runs, not when it is set.

<details class="deeper"><summary>Going deeper: what double quotes would change</summary>

With double quotes, the shell fills in the variable at the moment the trap is *set*, and the trap stores the finished text. Two things can then go wrong. If the variable is still empty, the trap will later remove nothing, and the temporary file stays. If its value holds a space or a special character, that text is read again as a command when the trap runs, and splits in the wrong places.

With single quotes, the shell stores the text as you typed it and looks up the value only at the end. The standard's own discussion of trap makes the same distinction between text expanded when trap is run and text expanded when the shell exits ([POSIX, Shell Command Language](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html)).

</details>

```mermaid
sequenceDiagram
  participant S as backup-check
  participant T as /tmp/backup-check.XXXXXX
  participant R as backups.txt
  S->>T: mktemp, then trap rm EXIT
  S->>T: one line per file, then the summary
  S->>R: mv (a rename on one file system, a copy across two)
  Note over S: exit: trap runs rm -f, nothing left
```

That is the run that works. The card follows a run that fails at the last step, to show the trap still cleans up.

```show
title: "The trap runs on the way out, success or failure"
text: "Step through three runs of backup-check side by side: a report path that works, one whose folder doesn't exist, and the same failing run with the trap line deleted."
simplifies: "The first run's temporary name was not recorded, so its cell says only created. The random parts (faZgnK, V4T6uQ) are the ones measured; yours will differ."
scene:
  type: lanes
  from: "bash-scripts-functions-errors README run, Task 4 (bash 5.2 on srv1)"
  lanes: [{good: "-o backups.txt"}, {bad: "-o /nonexistent"}, {notrap: "no trap line"}]
  slots: [{mk: mktemp}, {lines: write the report}, {mv: mv into place}, {exit: exit status}, {trap: "EXIT trap: rm -f"}]
simulate:
  - caption: "mktemp creates a private temporary file (mode 600) with a random name, and trap 'rm -f \"$tmp\"' EXIT is set: from here on, any way out runs rm -f on it."
    pins: {now: mk}
    mark: {good.mk: {text: created, tone: info}, bad.mk: {text: backup-check.faZgnK, tone: info}, notrap.mk: {text: backup-check.V4T6uQ, tone: info}}
  - caption: "The four check lines and the summary go into the temporary file, never straight into the report."
    pins: {now: lines}
    mark: {good.lines: "5 lines", bad.lines: "5 lines", notrap.lines: "5 lines"}
  - caption: "Within one file system, mv renames the file into place in one step, so a reader sees the old report or the new one, never half. Across file systems, as here from /tmp to /var/lib, it copies instead. In the other two runs mv fails: No such file or directory."
    pins: {now: mv}
    mark: {good.mv: {text: backups.txt 190 bytes, tone: ok}, bad.mv: {text: no such folder, tone: bad}, notrap.mv: {text: no such folder, tone: bad}}
  - caption: "The first run exits 1 because one backup had a problem. In the other two, mv's failure is not tested by if or ||, so set -e ends the script with mv's status, 1."
    pins: {now: exit}
    mark: {good.exit: {text: "exit 1 (problems 1)", tone: warn}, bad.exit: {text: "set -e: exit 1", tone: bad}, notrap.exit: {text: "set -e: exit 1", tone: bad}}
  - caption: "On its way out, bash runs the EXIT trap. In the failing run it removes the temporary file: ls /tmp/backup-check.* finds nothing. Without the trap line, /tmp/backup-check.V4T6uQ was left behind."
    pins: {now: trap}
    mark: {good.trap: {text: already moved, tone: muted}, bad.trap: {text: removed, tone: ok}, notrap.trap: {text: file left behind, tone: bad}}
```

**Predict.** If the `trap` line were left out, what would `ls /tmp/backup-check.*` show after the failing run?

**Task 4.** Make `backup-check` strict and give it `-o REPORT`. Compared with Task 2, the new lines are `set -euo pipefail`, `report=`, the `o:` option, and the main part from `tmp=$(mktemp …)` on:

```bash on:srv1
cat > /usr/local/bin/backup-check <<'EOF'
#!/bin/bash
# backup-check: say whether backup files look usable.
# usage: backup-check [-v] [-d DIR] [-o REPORT] [FILE...]   (no FILE: every backup in DIR)
set -euo pipefail

verbose=no
dir=/srv/backup
report=

usage() {
  echo "usage: backup-check [-v] [-d DIR] [-o REPORT] [FILE...]" >&2
  exit 2
}

# check_one FILE: print one line about FILE; return 0 if it looks usable, 1 if not
check_one() {
  local f=$1
  if [[ $verbose = yes ]]; then echo "checking $f"; fi
  case $f in
    *.tar.gz | *.tgz | *.tar.zst) ;;
    *) echo "NOT A BACKUP $f"; return 1 ;;
  esac
  if [[ ! -e $f ]]; then
    echo "MISSING $f"; return 1
  elif [[ ! -s $f ]]; then
    echo "EMPTY $f"; return 1
  fi
  echo "OK $f"
}

while getopts vd:o: opt; do
  case $opt in
    v) verbose=yes ;;
    d) dir=$OPTARG ;;
    o) report=$OPTARG ;;
    *) usage ;;
  esac
done
shift $((OPTIND - 1))

if [[ $# -eq 0 ]]; then
  shopt -s nullglob
  set -- "$dir"/*.tar.gz "$dir"/*.tgz "$dir"/*.tar.zst
  shopt -u nullglob
  if [[ $# -eq 0 ]]; then echo "NO BACKUPS in $dir"; exit 1; fi
fi

tmp=$(mktemp /tmp/backup-check.XXXXXX)
trap 'rm -f "$tmp"' EXIT

checked=0
problems=0
for f in "$@"; do
  checked=$((checked + 1))
  check_one "$f" >> "$tmp" || problems=$((problems + 1))
done
echo "checked $checked, problems $problems" >> "$tmp"

cat "$tmp"
if [[ -n $report ]]; then mv "$tmp" "$report"; fi
if [[ $problems -gt 0 ]]; then exit 1; fi
EOF
```

The new lines, one by one:

| Line | What it does |
|---|---|
| `set -euo pipefail` | strict mode for the whole script, from Part 3 |
| `report=` | the report path starts empty: no report unless `-o` is given |
| `getopts vd:o:` and `o) report=$OPTARG ;;` | a new option `-o`; the `:` after `o` means it takes a value, which `getopts` puts in `$OPTARG` |
| `tmp=$(mktemp /tmp/backup-check.XXXXXX)` | creates the private temporary file and keeps its name |
| `trap 'rm -f "$tmp"' EXIT` | removes it however the script ends; `-f` means no error if it is already gone |
| `check_one "$f" >> "$tmp"` | each verdict line is appended (`>>`) to the temporary file instead of the terminal |
| `echo "checked …" >> "$tmp"` | the summary goes there too |
| `cat "$tmp"` | shows the result on the terminal as before |
| `if [[ -n $report ]]; then mv "$tmp" "$report"; fi` | if a report path was given (`-n`: not empty), the finished file is renamed into place |

Then try both a good and an impossible report path:

```bash on:srv1
backup-check -o /var/lib/srvcheck/backups.txt; echo "exit $?"
ls -l /var/lib/srvcheck
backup-check -o /nonexistent/dir/r.txt >/dev/null; echo "exit $?"
ls /tmp/backup-check.*
```

| Line | What it does |
|---|---|
| `backup-check -o /var/lib/srvcheck/backups.txt` | writes the report to a folder that exists |
| `ls -l /var/lib/srvcheck` | lists that folder in long form: mode, owner, size and time |
| `backup-check -o /nonexistent/dir/r.txt >/dev/null` | asks for a report in a folder that doesn't exist; `>/dev/null` throws away the normal output, so you see only errors and the status |
| `ls /tmp/backup-check.*` | looks for any temporary file left behind |

### What happened

The first run printed the same five lines as Task 2 and `exit 1`. The rest of the output, measured:

```text
-rw------- 1 root root 190 Dec 15 17:17 backups.txt
mv: cannot move '/tmp/backup-check.faZgnK' to '/nonexistent/dir/r.txt': No such file or directory
exit 1
ls: cannot access '/tmp/backup-check.*': No such file or directory
```

**The report.** `backups.txt` is 190 bytes: the four check lines and the summary. Its mode is `rw-------`. `mv` kept the private mode `mktemp` gave the file, so only root can read it. `chmod 644` it if others should.

**The failing run.** `mv` could not move the file and said so, and `set -e` ended the script with mv's status, 1. The final `ls` found nothing: the trap removed the temporary file on the way out. With the `trap` line deleted, the same run left `/tmp/backup-check.V4T6uQ` behind (measured), which answers the Predict.

**Why `check_one` still returns 1 itself.** `check_one "$f" >> "$tmp" || …` is a tested call. So inside `check_one`, `set -e` is off, as Part 3 showed. If `check_one` relied on `set -e` to signal a problem, nothing would be counted. Its explicit `return 1` works either way.

**The habit to take away.** Strict mode, a trap and a temporary file protect against different things. Strict mode catches the failure you forgot. The trap cleans up after the failure you couldn't prevent. The temporary file keeps readers from seeing the result of either. A script that has only one of them is still exposed to the other two, which is why real administration scripts so often begin with the same few lines.

<details class="deeper"><summary>Going deeper: when mv is not a rename</summary>

A rename in one step only works when the old and the new name are on the same mounted file system; across file systems `rename(2)` fails with `EXDEV`, and `mv` falls back to copying the file and removing the original (GNU Coreutils manual, "mv invocation"). A reader could then see a half-copied report.

In this script the temporary file is in `/tmp` and the report in `/var/lib/srvcheck`; on srv1 `/tmp` is its own in-memory file system (tmpfs) and `/var/lib` is on the container's root (measured with `df -T /tmp /var/lib`), so here `mv` copies. Making the temporary file next to the report, `mktemp /var/lib/srvcheck/.report.XXXXXX`, keeps the move a one-step rename.

</details>

```quiz
question: "Why is the trap written trap 'rm -f \"$tmp\"' EXIT, in single quotes?"
choices:
  - text: "So $tmp is expanded when the trap runs, and the command is stored as written"
    correct: true
    why: "Single quotes stop expansion when the trap is set; bash expands the stored string as it exits."
  - text: "Because trap only accepts single-quoted strings"
    why: "trap takes any word; with double quotes $tmp would be expanded at once, which here would also work, but goes wrong if the variable changes later."
  - text: "To make the trap run on kill -9 too"
    why: "Nothing runs after SIGKILL, whatever the quoting: the kernel ends the process at once."
```

## Summary

- A function runs in its caller's shell, so it can change the caller's variables. Declaring a variable local keeps it inside the function.
- A function's return status says how it went, and its output carries the details. A status is one byte, so you measured that 300 comes back as 44.
- You split the backup check into functions. One function judges one file, and the loop only counts the problems.
- Strict mode stops a script on a failed command, on an unset variable, and on a failure anywhere in a pipeline.
- The exit-on-error option is ignored wherever a failure is being tested, including inside a function called as a condition. You saw a failed copy reported as a success that way.
- So make a function whose failure matters return a non-zero status itself.
- Write a report to a private temporary file and move it into place at the end. The move is one step only when both names are on the same file system.
- An exit trap removes the temporary file however the script ends, except after SIGKILL, which no process can catch.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Function | A named group of commands that runs in the caller's shell | Concepts for this lab |
| Local variable | A variable that exists only while its function runs | Part 1 |
| Return status | The number from 0 to 255 a function hands back | Concepts for this lab |
| Signal | A short notice the kernel delivers to a process | The exit statuses you will meet |
| SIGTERM | The signal that asks a process to stop; the process can catch it | The exit statuses you will meet |
| SIGKILL | The signal that ends a process at once and can't be caught | The exit statuses you will meet |
| Strict mode | The set of options that make a script stop on errors it didn't expect | Strict mode in one line |
| pipefail | The option that makes a pipeline fail if any part of it fails | Strict mode in one line |
| Trap | Commands bash runs on an event, here when the script exits | Part 4 |
| Atomic | Done in one step that nobody can see half finished | Part 4 |
| Temporary file | A private file with a random name, here holding the report until it is complete | Part 4 |

## Verify

```console
labctl check bash-scripts-functions-errors
```

The **Checks** panel runs the same checks.

## Security lens

- **Predictable temporary names.** A name like `/tmp/report.$$` (`$$` is the script's process number) can be guessed. Another user can create it first, as a link to a file root owns, and root's script then writes through it. `mktemp` picks a random name and creates the file with mode 600 in one step. To find the risk in a script, run `grep -n '/tmp/' script` and read each line.
- **A failed `cd`.** A script that carries on after a failed `cd` runs the rest in the wrong place; with `rm` that is how folders get emptied. `cd /srv/backup || exit 1`, or `set -e`, stops it.
- **The blind spot of `set -e`.** It can't see failures inside a tested function. Treat it as a net, and test the commands whose failure matters with `if` or `||`.
- **Half-written reports.** A report written in place can be read half-finished, and a check that reads it decides on half the data. Write to a temporary file and `mv` it.

## Further consideration

1. The trap removes the temporary file, but the report keeps mode 600. Who should be able to read it, and where in the script would you set that, given that `mv` keeps the temporary file's mode?
2. Some teams avoid `set -e` entirely and test every command. What would that cost in `backup-check`, and which failures would each style catch that the other misses?

## Reference

- [GNU Bash manual, Shell Functions](https://www.gnu.org/software/bash/manual/bash.html#Shell-Functions): definition, positional parameters inside a function, `return`, `local` and dynamic scope (Parts 1, 2)
- [GNU Bash manual, Bash Builtins: local](https://www.gnu.org/software/bash/manual/bash.html#index-local): `local` and its own exit status (Part 1)
- [GNU Bash manual, Exit Status](https://www.gnu.org/software/bash/manual/bash.html#Exit-Status): 126, 127, 128+n, a status from 0 to 255 (Concepts)
- [GNU Bash manual, The Set Builtin](https://www.gnu.org/software/bash/manual/bash.html#The-Set-Builtin): `-e` and the contexts where it is ignored, `-u`, `-o pipefail` (Concepts, Part 3)
- [GNU Bash manual, Pipelines](https://www.gnu.org/software/bash/manual/bash.html#Pipelines): a pipeline's status with and without `pipefail` (Part 3)
- [GNU Bash manual, Bourne Shell Builtins: trap](https://www.gnu.org/software/bash/manual/bash.html#index-trap): `trap … EXIT` (Part 4)
- [signal(7)](https://man7.org/linux/man-pages/man7/signal.7.html): SIGTERM 15, SIGKILL 9 that cannot be caught (Concepts, Part 4)
- [mktemp(1)](https://man7.org/linux/man-pages/man1/mktemp.1.html): the `X` template and mode 600 (Part 4)
- [rename(2)](https://man7.org/linux/man-pages/man2/rename.2.html): a rename within one file system replaces the target in one step, which is what `mv` uses; `EXDEV` across file systems (Part 4)
- [GNU Coreutils manual, mv invocation](https://www.gnu.org/software/coreutils/manual/html_node/mv-invocation.html): `mv` copies and removes when it cannot rename across file systems (Part 4)
- [S. R. Bourne, "UNIX Time-Sharing System: The UNIX Shell"](https://archive.org/details/bstj57-6-1971): the shell goes on after a failure unless -e is set; trap for removing temporary files (Concepts, Part 4)
- [POSIX.1-2024 Rationale, Shell Command Language](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html): exit statuses above 128 and the wrap at 256 (C.2.8.2), pipeline status and pipefail (C.2.9.2), functions in the current environment and the rejected local command and typeset (C.2.9.5) (Concepts, Part 1 and its fold)
- [POSIX.1-2024, Shell Command Language](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the purpose of -u (spelling mistakes in variable names and unset positional parameters), -e matching the 1988 KornShell, when trap's text is expanded (Concepts, Parts 3, 4)
- [David G. Korn, "ksh: An Extensible High Level Language"](https://www.usenix.org/publications/library/proceedings/vhll/full_papers/korn.ksh.a): functions with automatic variables among the needs of a scripting language (Introduction)
- [POSIX rename](https://pubs.opengroup.org/onlinepubs/9799919799/functions/rename.html): the action must be atomic (Part 4)
- [OpenBSD mktemp(3)](https://man.openbsd.org/mktemp.3): the race between choosing a name and creating the file (Part 4)
- [OpenBSD mktemp(1)](https://man.openbsd.org/mktemp.1): the command first appeared in OpenBSD 2.1 (Part 4 and its fold)
