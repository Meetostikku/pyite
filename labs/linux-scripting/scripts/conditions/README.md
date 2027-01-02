# Tests and conditions: test, [[ ]], if and case

## Introduction

**What a condition is, and the problem it solves.** A script that only runs its commands in order can't notice that something is wrong: an empty backup file, or a disk that is nearly full. To be trusted, it has to ask a question and take one path or another. Most programming languages answer such questions with a true/false type. The shell has none. It decides on the **exit status** of a command, the number every command hands back when it ends, and `test`, `[`, `[[ ]]`, `if` and `case` are the tools built on that number.

**Where it came from.** The primer (`bash-primer`) tells how Stephen Bourne's 1978 shell made a file of commands into a program. In that shell a command's return code, today's exit status, steers the flow of control ([Bourne 1978](https://archive.org/details/bstj57-6-1971)). The single-bracket `test` is part of the Portable Operating System Interface (POSIX) standard ([POSIX test](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html)). The double-bracket form came later, from the KornShell, a shell written by David Korn at Bell Laboratories ([Korn, ksh paper](https://www.usenix.org/publications/library/proceedings/vhll/full_papers/korn.ksh.a)).

**Where it's used today.** Both forms are in daily use. Most of Debian's system scripts start with `#!/bin/sh`, which Debian points at Dash, a small shell that follows the standard ([Debian Wiki, Shell](https://wiki.debian.org/Shell)). The double-bracket form is an extension that bash, ksh and zsh have and the standard doesn't ([POSIX test, Rationale](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html)).

**Where this lab fits.** This is lab 1 of a series of five: conditions (lab 1), arguments and loops (lab 2), functions and errors (lab 3), expansions and arrays (lab 4) and automation (lab 5). The text refers to them by these numbers. It follows the reading `bash-primer`; the next lab is `bash-scripts-input-loops`.

## Before you start

- `bash-primer`: what a script is and how bash runs one.
- `basics-linux-scripting`: variables, `$?`, `&&` and `||`, a first script with `$1`.
- `shell-files-expansion`: quoting, word splitting and globs, and `set -x`.

## Scenario

`srv1` is the office's small Linux server, and you are its administrator. Every night a job writes a backup into `/srv/backup`. One night last week it wrote an empty file, and nobody noticed. A colleague's disk alert has a problem too: it goes off when it shouldn't.

In this series you build the server's admin scripts one step at a time. This lab starts with the decision every script makes: is this true, and what do I do if it isn't?

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

Open a terminal on `srv1` from the topology; you are `root`. The shell is GNU Bash 5.2 (`bash --version` says `5.2.37`).

**What's real here.** Both nodes are containers: small Linux systems that share one virtual machine. They run systemd as their first process, like a real server. Nothing about bash is simulated: every command, error message and exit status here is what Debian 13's bash gives on any server. Two things stand in for real life:

| Stand-in | In this lab | On a real server |
|---|---|---|
| the backups in `/srv/backup` | made by a setup script when the lab starts: small archives named after recent days, one empty file for the failed run, one name with a space, and a stray `notes.txt`. Your dates depend on the day you started, so they differ from the ones printed here | written by a nightly backup job |
| `disk-alert` | doesn't measure the disk: you type the percentage yourself, as in `disk-alert 42`, so you can try any value | its comment says a monitoring system calls it with the percentage of `/` in use |

## Concepts for this lab

The primer (`bash-primer`) explains exit codes and word splitting in depth. This section gives the short version this lab uses.

### A condition is a command

Most programming languages have a true/false type. The shell doesn't. It has **exit statuses** instead. Every command ends with a number from 0 to 255, and the shell keeps that number in `$?`. Zero means success. Anything else means some kind of failure (`basics-linux-scripting` measured this with `ping` and `curl`).

`if`, `while`, `&&` and `||` don't look at true or false. They run a command and look at its exit status: 0 counts as "yes", anything else as "no". So the thing after `if` is not an expression. It is a command:

**Why a command and not an expression.** Put yourself in the shell's place: its job is to run other people's programs, and it has no idea what they do inside. The one answer every program already gives is its exit status.

By building decisions on that number, the shell can branch on any program ever written, including ones written after the shell was. Bourne's 1978 paper describes it just so: if and while test the value a command returns, with zero as success by convention ([Bourne 1978](https://archive.org/details/bstj57-6-1971)). The cost is that the shell never knows *why* something failed unless the program chose a helpful number.

```bash on:srv1
if grep -q alice /etc/passwd; then echo "alice has an account"; fi
```

Read it as "if `grep` finds `alice` in `/etc/passwd`, then print the message":

| Piece | What it does |
|---|---|
| `grep -q alice /etc/passwd` | the condition; `-q` (quiet) makes `grep` print nothing and only exit 0 for a match, 1 for none |
| `then echo …;` | runs when the condition exits 0 |
| `fi` | `if` backwards: closes the `if` |

Some questions have no program to answer them: is this string empty? Is this number bigger? Does this file exist? For those, bash has commands whose only job is to answer with an exit status: `test`, `[` and `[[`.

**Why file questions need a tool of their own.** You could find out whether a file exists by trying to open it. The authors of the POSIX standard added the existence test because it is the only way for a script to find out if a file exists without trying to open it ([POSIX test, Rationale](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html)).

### Three spellings of one question

| You write | What it is | Where it comes from |
|---|---|---|
| `test -e FILE` | a builtin command | the Portable Operating System Interface (POSIX) standard; also `/usr/bin/test` |
| `[ -e FILE ]` | the same builtin under another name; its last argument must be `]` | POSIX; also `/usr/bin/[` |
| `[[ -e FILE ]]` | a keyword: part of bash's grammar, like `if` | bash (and ksh, zsh); not POSIX |

A **builtin** is a command built into bash itself, so no separate program has to start. A **keyword** is a word of the shell's own language, like `if` or `fi`. `type -a [ [[` shows the difference on `srv1`:

```text
[ is a shell builtin
[ is /usr/bin/[
[[ is a shell keyword
```

`[` is a builtin, and a separate program `/usr/bin/[` also exists (bash uses its builtin first). `[[` is a keyword, with no program behind it.

That one word, **keyword**, is the whole story of this lab. A builtin like `[` is an ordinary command: bash first expands the line (variables, globs, word splitting, as `shell-files-expansion` taught), then hands `[` the words that are left. A keyword is seen by bash *before* expansion, so bash can treat what is inside `[[ … ]]` specially. Part 2 shows how.

The POSIX authors considered the double form twice and left it out, so it remains an extension: bash, ksh and zsh have it, and the standard doesn't ([POSIX test, Rationale](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html)). Part 2's fold "Going deeper: where the double brackets came from" gives their reasons.

### The operators you will use

| Question | Operator | Example |
|---|---|---|
| string empty / not empty | `-z S` / `-n S` | `[[ -z $name ]]` |
| strings equal / different | `=` (or `==`) / `!=` | `[[ $answer = yes ]]` |
| numbers compared | `-eq -ne -lt -le -gt -ge` | `[[ $used -gt 80 ]]` |
| file exists / regular file / directory | `-e` / `-f` / `-d` | `[[ -d /srv/backup ]]` |
| file has data (size above zero) | `-s` | `[[ -s $f ]]` |
| file newer than another | `-nt` | `[[ $f -nt /etc/hostname ]]` |
| not, and, or | `!`, `&&`, `\|\|` (only in `[[ ]]`, except the first, which the single-bracket form has too) | `[[ -f $f && ! -s $f ]]` |

The last example reads "`$f` is a regular file **and** it does **not** have data": in other words, an empty file.

## Part 1 — `test` and `[`: a command that answers

### The idea

`[` is a command, so everything you know about how bash builds a command line applies to it. That is the source of the most common bug in shell scripts: a variable without quotes.

An unquoted `$v` whose value has a space is split there into several words. An empty one disappears completely. Either way, `[` receives a different number of words than you wrote, and answers a different question.

### See it

Set a variable whose value has a space, then test it twice: once without quotes and once with them. `echo "exit $?"` after each test prints the test's exit status.

```bash on:srv1
v="office server"
[ $v = "office server" ]; echo "exit $?"
[ "$v" = "office server" ]; echo "exit $?"
```

```text
bash: [: too many arguments
exit 2
exit 0
```

The unquoted test failed with status 2; the quoted one exited 0, "yes, equal". To see why, turn on `set -x` (from `shell-files-expansion`) and run the two tests again. bash then prints each command after expansion, just before it runs it, on a line starting with `+`. Quotes in that line mark where each word begins and ends:

```text
+ '[' office server = 'office server' ']'
+ '[' 'office server' = 'office server' ']'
```

The first time, `[` got four words before `]`: `office`, `server`, `=` and `office server`. That is not a question it knows, so it says so and exits **2**.

Why 2 and not 1? The POSIX standard gives `test` three kinds of answer:

| Exit status | Means |
|---|---|
| 0 | true |
| 1 | false |
| above 1 | an error: "I couldn't even read the question" |

With quotes, `[` got three words, the form *string = string*, and could answer.

**Why a third answer is worth having.** Imagine a guard who says only "yes" or "no". If he misheard the question, "no" sounds like a real answer. A separate number for "I didn't understand" lets a careful script tell a false statement from a broken test.

The catch is that a plain if treats 1 and 2 alike, since both are "not zero". In practice the only sign is the message on the screen, and in an unattended script nobody is looking at the screen.

```show
title: "What [ receives from an unquoted variable"
text: "Step through the two tests from the README: unquoted, then quoted, then both again under set -x."
simplifies: "Output as printed on srv1; the set -x lines are shown without the error and exit lines that follow them."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "bash-scripts-conditions, bash 5.2.37 on pyite/linux (README run)"}
simulate:
  - caption: "v holds office server. Unquoted, [ gets the value cut at the space, can't read the question, and exits 2: an error, not a no."
    run:
      cmd: "v=\"office server\"; [ $v = \"office server\" ]; echo \"exit $?\""
      out: |
        bash: [: too many arguments
        exit 2
      hl: {"too many arguments": bad, "exit 2": bad}
  - caption: "Quoted, \"$v\" stays one word. [ gets string = string and answers 0: equal."
    run:
      cmd: "[ \"$v\" = \"office server\" ]; echo \"exit $?\""
      out: "exit 0"
      hl: {"exit 0": ok}
  - caption: "set -x prints each command after expansion. The quotes in the trace show where each word starts: office and server are two words, four before ]."
    run:
      cmd: "set -x; [ $v = \"office server\" ]"
      out: "+ '[' office server = 'office server' ']'"
      hl: {"office server =": bad}
  - caption: "With quotes the trace shows three words before ]: 'office server', =, 'office server'. That is the form [ knows."
    run:
      cmd: "[ \"$v\" = \"office server\" ]"
      out: "+ '[' 'office server' = 'office server' ']'"
      hl: {"'office server' =": ok}
```

An empty variable is quieter and worse. `empty` has never been set, so it is empty. Unquoted, it vanishes:

```bash on:srv1
[ $empty = yes ]; echo "exit $?"
```

```text
bash: [: =: unary operator expected
exit 2
```

`[` was left with two words, `=` and `yes`. With two words, `test` expects the first to be an operator that takes one value, such as `-n` or `-z` (a **unary operator**). `=` isn't one, so this time the error says that.

Sometimes the leftover words still make a valid question, and then there is no error. POSIX says a single word on its own is true if it is not empty. Keep that rule in mind.

**Predict.** With `nothing` set to the empty string, what exit status does `[ -n $nothing ]` give: 0 (true) or 1 (false)?

**Task 1.** Measure it. The block sets `nothing` to the empty string (`nothing=`), then prints the exit status of four tests: `-n` and `=`, each unquoted and quoted. Your answer is the four numbers, in order:

```bash on:srv1
nothing=
[ -n $nothing ]; echo "exit $?"
[ -n "$nothing" ]; echo "exit $?"
[ $nothing = "" ]; echo "exit $?"
[ "$nothing" = "" ]; echo "exit $?"
```

Type your answer line yourself, your four numbers in place of `A B C D`: `echo "A B C D" > /root/answers/empty-tests`. The check runs the same tests on `srv1` and compares.

### What happened

```text
exit 0
exit 1
bash: [: =: unary operator expected
exit 2
exit 0
```

Unquoted, the empty variable vanished and left `[` one word, `-n`. By the one-word rule a non-empty word is true, so the test said **0: yes, not empty**: the opposite of the truth.

Quoted, `[` got two words: `-n` and an empty string. Now it asked the real question, "is this string not empty?", and answered 1: no.

The `=` pair repeats `[ $empty = yes ]`: unquoted, two words and status **2**; quoted, two empty strings compared, 0.

That is dangerous: `if [ -n $password ]` lets everyone in when the password is missing. Inside `[ ]`, always put variables in double quotes.

<details class="deeper"><summary>Going deeper: why not to join tests inside one pair of brackets</summary>

Older scripts often join two questions inside a single test with the operators -a (and) and -o (or). The trouble is the same as with the vanishing variable. The test command sees only a row of words, and it must guess which words are operators and which are your data. If a file happens to be named like an operator, the guess goes wrong.

POSIX calls these two operators error-prone, and advises separate tests joined by the shell's own "and" and "or" instead ([POSIX test, Rationale](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html)). The shell reads its own operators before it replaces any variable, so your data can't be mistaken for them.

</details>

```quiz
question: "With f set to \"my notes.txt\", what does [ -e $f ] do?"
choices:
  - text: "[ gets -e, my and notes.txt, cannot parse three arguments that way, and exits 2"
    correct: true
    why: "Word splitting cut the unquoted value at the space before [ ran."
  - text: "It checks whether \"my notes.txt\" exists"
    why: "That needs \"$f\" in quotes, so the value stays one word."
  - text: "It checks only whether a file called my exists"
    why: "[ sees the extra word notes.txt and reports an error rather than ignoring it."
```

## Part 2 — `[[ ]]`: strings against numbers

### The idea

`[[ ]]` exists so that you don't have to quote everything. It is a keyword, so bash reads it before expanding the line. The bash manual (section "Conditional Constructs") says that inside `[[ ]]` there is no word splitting and no filename expansion (globs). Variables are still replaced by their values, but `$v` stays one word, and an empty `$v` stays an empty word. So `[[ $v = "office server" ]]` exits 0 with no quotes around `$v`.

**What it buys, and what it doesn't.** With the double form, an empty or spaced value can no longer change the *shape* of the question. That removes the bug from Part 1 completely. It does not make your question the right one. The colleague's script below uses the double brackets correctly and still gives wrong answers, because it asks a question about text when it means numbers.

<details class="deeper"><summary>Going deeper: what set -x shows for [[ ]]</summary>

Here is `set -x` showing `[[ $v = "office server" ]]`, with `v` still set to `office server`:

```text
+ [[ office server = \o\f\f\i\c\e\ \s\e\r\v\e\r ]]
```

There is one word on each side of `=`, and the test exits 0. The left side is printed bare, but it is still one word. The backslashes on the right are `set -x`'s way of showing that you quoted that side: every character is compared as plain text, not as a pattern (Part 4 explains patterns in `[[ ]]`).

</details>

The price is that `[[` only exists in bash, ksh and zsh. A script that uses it must start with `#!/bin/bash`, not `#!/bin/sh`, because `sh` only promises what POSIX describes, and POSIX has no `[[`.

<details class="deeper"><summary>Going deeper: where the double brackets came from</summary>

The double-bracket form came from the KornShell, as the Introduction says. The people writing the POSIX standard first put it in their draft and then took it out again. Their objection was that the real problem is people misusing the single-bracket test, and that adding a second one to the shell is the wrong cure.

It was proposed again for the 2024 edition and rejected again: existing versions were error-prone in similar ways, and differed too much from shell to shell ([POSIX test, Rationale](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html)).

</details>

**When the price matters.** On a server you run yourself, where bash is always installed, there is little reason to avoid the double brackets. It matters when a script travels: into a tiny container image, or onto another Unix system, where sh may be a different and smaller shell. The failure is easy to recognize, because such a shell looks for a *command* called by that odd name and reports that it isn't found.

### Text order is not number order

Two families of operators look alike and mean different things:

| Operator | Compares as | `9` against `80` |
|---|---|---|
| `<`, `>` | text, character by character, in the sort order of the locale (the system's language settings) | `9` is after `8`, so `[[ 9 > 80 ]]` is **true** |
| `-lt`, `-gt` | whole numbers | `[[ 9 -gt 80 ]]` is false |

Text comparison works like a dictionary: it compares the first characters, and only looks further if they are the same. Measured on `srv1`:

| Test | Exit status | Why |
|---|---|---|
| `[[ 9 > 80 ]]` | 0 (true) | as text, `9` sorts after `8` |
| `[[ 100 > 80 ]]` | 1 (false) | as text, `1` sorts before `8` |
| `[[ 9 -gt 80 ]]` | 1 (false) | as numbers, 9 is smaller than 80 |

Text order is what `sort` uses for names, and it is right for names. For numbers you need `-gt`, or arithmetic `(( 100 > 80 ))`, which lab 4 teaches.

**Why two sets of operators?** In many languages a value knows whether it is a number. In bash, a variable's value is a string of characters ([Ramey, "The Bourne-Again Shell"](https://aosabook.org/en/v1/bash.html)). So nothing about the value 9 tells bash that you mean the number nine. The operator has to carry that information: letters for numbers, symbols for text.

It reads backwards to most newcomers, and nothing warns you when you pick the wrong one, because comparing 9 and 80 as text is a perfectly legal thing to ask.

<details class="deeper"><summary>Going deeper: > inside plain [ ] writes a file</summary>

In plain `[ ]`, `>` is worse still: there it is a redirection, the same `>` that sends output to a file. `[ 9 > 80 ]` runs `[ 9 ]` (true, one non-empty word) and creates an empty file called `80` in the current directory. That is how a stray file named after a number turns up in a home directory.

</details>

```show
title: "Comparing 9 and 80 as text and as numbers"
text: "Step through the three tests measured on srv1, then the colleague's disk-alert before the fix."
simplifies: "Text comparison is shown on digits only; with letters the locale's collation order decides, which is not always plain character codes."
scene:
  type: table
  from: "bash-scripts-conditions, bash 5.2.37 on srv1 (README runs)"
tables:
  "[[ ]] on srv1":
    columns: [test, exit status, compares as]
    rows: []
  "disk-alert before the fix":
    columns: [run, prints]
    rows: []
simulate:
  - caption: "With >, [[ compares text, character by character: 9 against 8. 9 sorts after 8, so the answer is true before the 0 is looked at."
    tables: {"[[ ]] on srv1": {set: [["[[ 9 > 80 ]]", "0 (true)", "text: 9 after 8"]]}}
    mark: {"[[ ]] on srv1": {"[[ 9 > 80 ]]": bad}}
  - caption: "The same rule makes 100 smaller than 80: as text, 1 sorts before 8."
    tables: {"[[ ]] on srv1": {set: [["[[ 100 > 80 ]]", "1 (false)", "text: 1 before 8"]]}}
    mark: {"[[ ]] on srv1": {"[[ 100 > 80 ]]": bad}}
  - caption: "With -gt, [[ reads both sides as whole numbers: 9 is not greater than 80, so the status is 1."
    tables: {"[[ ]] on srv1": {set: [["[[ 9 -gt 80 ]]", "1 (false)", "numbers: 9 < 80"]]}}
    mark: {"[[ ]] on srv1": {"[[ 9 -gt 80 ]]": ok}}
  - caption: "disk-alert used >. Two of its three answers were wrong: 9% raised an alarm and 100% didn't. 85 was right by luck, as two-digit numbers sort the same both ways."
    tables: {"disk-alert before the fix": {set: [[disk-alert 9, "ALERT: / is 9% full"], [disk-alert 85, "ALERT: / is 85% full"], [disk-alert 100, "ok: / is 100% full"]]}}
    mark: {"disk-alert before the fix": {disk-alert 9: bad, disk-alert 85: ok, disk-alert 100: bad}}
```

**Predict.** `disk-alert` is the colleague's script. Read it with `cat /usr/local/bin/disk-alert`. Which of `disk-alert 9`, `disk-alert 85` and `disk-alert 100` will print the wrong answer?

**Task 2.** Run all three, then fix the comparison so that the script compares numbers, and run them again. The block shows the script, runs it with each value (`;` runs the commands one after another on one line), and opens the script in `nano`, a simple text editor:

```bash on:srv1
cat /usr/local/bin/disk-alert
disk-alert 9; disk-alert 85; disk-alert 100
nano /usr/local/bin/disk-alert
```

In the editor, change `[[ $used > $limit ]]` to `[[ $used -gt $limit ]]` and save: Ctrl+O writes the file, Enter accepts the file name, and Ctrl+X leaves the editor. Then run `disk-alert 9; disk-alert 85; disk-alert 100` again.

### What happened

Before the fix:

```text
ALERT: / is 9% full (limit 80%)
ALERT: / is 85% full (limit 80%)
ok: / is 100% full (limit 80%)
```

Two of the three answers were wrong, in both directions: a nearly empty disk (9%) raised an alarm, and a full one (100%) didn't. `85` against `80` happened to be right. Two-digit numbers sort as text the same way they sort as numbers, so the bug survived any test with values between 10 and 99.

After the fix, `-gt` compares numbers and the three answers become `ok`, `ALERT`, `ALERT`. The lesson for testing any script: include the edges, such as one digit, three digits and zero, not only typical values.

```quiz
question: "Inside [[ ]], which test is true?"
choices:
  - text: "[[ 100 -gt 80 ]]"
    correct: true
    why: "-gt compares whole numbers, and 100 is greater than 80."
  - text: "[[ 100 > 80 ]]"
    why: "> compares text; the first characters are 1 and 8, and 1 sorts first, so this is false."
  - text: "[[ 9 -gt 80 ]]"
    why: "As numbers 9 is smaller than 80, so this is false; only the text comparison says 9 comes after 80."
```

## Part 3 — `if`, `elif`, `else`: one answer from several tests

### The idea

The empty backup from last week should have been caught by a script that looks at each night's file and says one of three things: it is missing, it is empty, or it looks fine. That is a chain of questions where the first "yes" decides, which is what `if … elif … else … fi` is.

**Why the odd closing word.** An if that ends with its own name backwards looks like a joke, but it solves a real problem. At a prompt, the shell runs your command as soon as it is complete. If the else part were optional and nothing marked the end, the shell could not know the if was finished until it had read your *next* command. Bourne gives that as his reason for the closing word: it also removes any doubt about which if an else belongs to ([Bourne 1978](https://archive.org/details/bstj57-6-1971)).

### How it works

bash works down the chain and stops at the first "yes":

1. It runs the command after `if`. If that exits 0, bash runs the `then` part and skips the rest.
2. Otherwise it tries each `elif` ("else if") in turn, the same way.
3. If none exits 0, it runs the `else` part.

The exit status of the whole `if` is that of the last command it ran, or 0 when no branch ran (bash manual, "Conditional Constructs"). A script sets its own exit status with `exit N`, which also stops the script; without an `exit`, its status is that of the last command it ran.

```mermaid
flowchart TD
  A["[[ ! -e $f ]]"] -->|yes| M["MISSING, exit 1"]
  A -->|no| B["[[ ! -s $f ]]"]
  B -->|yes| E["EMPTY, exit 1"]
  B -->|no| O["OK, exit 0"]
```

Order matters: `-s` is also false for a file that doesn't exist, so testing `-s` first would call a missing file empty.

```show
title: "The empty backup goes through the chain"
text: "Step through backup-check on the 0-byte backup, one test at a time, then the other two files of Task 3."
simplifies: "Each test is one cell; in the shell each asks the kernel for the file's details with one stat() call. Dates are the README run's, on a lab started 15 December."
scene:
  type: lanes
  from: "bash-scripts-conditions, backup-check on srv1 (README run, Task 3)"
  lanes: [{d13: "…12-13 (0 bytes)"}, {d14: "…12-14"}, {d15: "…12-15 (none)"}]
  slots: [{ne: "missing? if ! -e"}, {ns: "empty? elif ! -s"}, {el: "else: looks usable"}, {out: "what it prints, $?"}]
simulate:
  - caption: "if [[ ! -e $f ]]: the 0-byte file exists, so ! -e is false. The then part is skipped and bash tries the elif."
    pins: {now: ne}
    mark: {d13.ne: {text: "false: it exists", tone: muted}}
  - caption: "elif [[ ! -s $f ]]: its size is 0, so -s is false and ! -s is true. This branch runs."
    pins: {now: ns}
    mark: {d13.ns: {text: "true: 0 bytes", tone: warn}}
  - caption: "The branch prints EMPTY and runs exit 1, so the caller learns there is a problem. else is never reached."
    pins: {now: out}
    mark: {d13.el: {text: skipped, tone: muted}, d13.out: {text: "EMPTY, exit 1", tone: bad}}
  - caption: "The good backup fails both tests and reaches else: OK, exit 0. The missing one stops at the first test: MISSING, exit 1."
    pins: {now: null}
    mark: {d14.ne: {text: false, tone: muted}, d14.ns: {text: false, tone: muted}, d14.el: {text: runs, tone: ok}, d14.out: {text: "OK, exit 0", tone: ok}, d15.ne: {text: "true: none", tone: warn}, d15.out: {text: "MISSING, exit 1", tone: bad}}
```

**Predict.** If `backup-check` had no `exit 1` lines, what exit status would it give for the empty file, and why?

**Task 3.** Write `/usr/local/bin/backup-check`, make it executable, and run it on a good, an empty and a missing backup. Here is what each part of the block does:

| Part | What it does |
|---|---|
| `cat > /usr/local/bin/backup-check <<'EOF'` … `EOF` | a **here-document**: writes every line in between into the file ("What happened" says why `EOF` is in quotes) |
| `f=$1` (in the script) | stores the first argument, the file name you pass, in `f`; the `if` chain tests that file |
| `chmod 755 …` | makes the file executable, so you can run it by name |
| `cd /srv/backup; ls -l` | moves to the backup folder and lists the files with their sizes; the empty one shows size `0` |
| `backup-check …; echo "exit $?"` | runs the check on one name and prints its exit status |

The dates in the names depend on the day your lab started (see "What's real here"):

```bash on:srv1
cat > /usr/local/bin/backup-check <<'EOF'
#!/bin/bash
# backup-check: say whether one backup file looks usable.
f=$1
if [[ ! -e $f ]]; then
  echo "MISSING $f"
  exit 1
elif [[ ! -s $f ]]; then
  echo "EMPTY $f"
  exit 1
else
  echo "OK $f"
fi
EOF
chmod 755 /usr/local/bin/backup-check
cd /srv/backup; ls -l
backup-check office-2026-12-14.tar.gz; echo "exit $?"
backup-check office-2026-12-13.tar.gz; echo "exit $?"
backup-check office-2026-12-15.tar.gz; echo "exit $?"
```

Use your own dates. The example was made on a lab started on 15 December, so it uses the newest file (yesterday's, the 14th), the 0-byte one (the 13th) and today's (the 15th), which doesn't exist.

### What happened

```text
OK office-2026-12-14.tar.gz
exit 0
EMPTY office-2026-12-13.tar.gz
exit 1
MISSING office-2026-12-15.tar.gz
exit 1
```

Each file took a different branch: the good one reached `else` and exited 0, and the other two each stopped at their own test and exited 1. So a caller can tell "fine" from "problem" by the exit status alone, without reading the text.

**What would break without it.** Picture the nightly job calling this check and then deleting last week's copy. If the check prints a warning but exits 0, the job reads "fine" and deletes the only good backup left. People read words. Programs read the number.

Three details made this work:

| Detail | Why it matters |
|---|---|
| `<<'EOF'` in quotes (from `shell-text-streams`) | bash wrote the script exactly as typed, `$f` included; without the quotes your shell would have put its own values of `$f` and `$1` (probably empty) into the file |
| no quotes needed inside `[[ ]]` | `$f` stays one word even for `office-2026-12-06 copy.tar.gz`, whose name has a space; outside, in `echo "OK $f"`, the quotes are still needed |
| the `exit 1` lines | without them the script ends after `echo`, which succeeds, so it would exit 0 for the empty file: printing a warning is not the same as reporting one |

```quiz
question: "Why does backup-check test ! -e before ! -s?"
choices:
  - text: "-s is false for a missing file too, so testing it first would call every missing file EMPTY"
    correct: true
    why: "-s is true only for a file that exists and has a size above zero; the first test that says yes decides."
  - text: "-e is faster than -s"
    why: "Both read the same file information; the order is about meaning, not speed."
  - text: "elif branches run in reverse order"
    why: "bash tries if, then each elif top to bottom, and stops at the first that exits 0."
```

## Part 4 — `case` and `&&` / `||`: patterns and guards

### The idea

Two things are still wrong. `backup-check notes.txt` says `OK notes.txt`, because any file with data passes. And `backup-check` with no argument says `MISSING ` with nothing after it, then exits 1, as if a backup were missing. The first needs a match on the *name*; the second needs the script to refuse to start without what it needs.

### How `case` works

`case` sorts one word into kinds by its shape, like a mail room sorting letters by the address on the envelope without opening them. The form is `case WORD in PATTERN) commands ;; … esac`. bash tries the patterns from top to bottom, runs the commands of the first one that matches, and stops.

| Piece | Meaning |
|---|---|
| `WORD` | the text to sort, here `$f` |
| `PATTERN)` | a glob pattern, with the same `*`, `?` and `[…]` as for file names; `*.tar.gz` means "anything ending in `.tar.gz`" |
| `;;` | ends that pattern's commands |
| `\|` | separates alternatives: `*.tgz \| *.tar.zst` matches either |
| `*)` | matches anything: the catch-all, placed last |
| `esac` | `case` backwards: closes it |

Patterns match the text only: nothing is looked up on disk. A file called `notes.tar.gz` that holds a shopping list would still match.

**Why order matters here.** The shell takes the first pattern that fits and never tells you that a later one would fit too. Bourne explains that this is deliberate: working out whether two patterns overlap is hard, so no check is made. He admitted it "could lead to obscure bugs", though in practice it seemed not to be a problem ([Bourne 1978](https://archive.org/details/bstj57-6-1971)).

The working rule is to go from the most specific pattern to the least. A catch-all placed first would swallow everything, and the branches below it would never run.

`[[ ]]` can match patterns too: `[[ $f == *.txt ]]` is true for `notes.txt`. Quote the pattern (`[[ $f == "*.txt" ]]`) and it becomes a literal string, measured false. `case` is clearer once there are three or more kinds.

### How `&&` and `||` lists work

`a && b` runs `b` only if `a` exits 0 ("and then"). `a || b` runs `b` only if `a` fails ("or else"). Chained, they are read left to right, and each one looks at the status of the command just before it. That makes `a && b || c` different from if / then / else, as this line shows (`true` always exits 0 and `false` always exits 1):

```bash on:srv1
true && false || echo "ran anyway"
```

```text
ran anyway
```

`c` ran although `a` succeeded, because `b` failed. An `if` would never run both `b` and `c`.

**Why the operators rank equally.** In the C language, "and" binds more tightly than "or". The POSIX authors considered giving the shell the same rule, and decided against it, because old scripts would have broken in subtle ways ([POSIX Rationale, C.2.9.3](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)). So a habit carried over from C or a similar language misleads you here.

<details class="deeper"><summary>Going deeper: where the list operators came from</summary>

Bourne took the and-list and or-list operators from the computer scientist John McCarthy's "andf" and "orf" operators ([Bourne 1978](https://archive.org/details/bstj57-6-1971)).

</details>

So use `&&` / `||` for one short action, such as a **guard**: a line at the top of a script that stops it when something it needs is missing. `[[ -n $f ]] || { …; exit 2; }` reads "`$f` is not empty, or else stop". Use `if` when you mean either/or. The braces `{ …; }` group several commands into one, so the `exit` belongs to the guard (the `;` before `}` is required).

**Why the braces are so fussy.** A brace isn't an operator like the pipe sign; it is a word, as if and then are. The shell only sees a word when there is a space after it, and only looks for a word like this where a new command can begin, which is what the semicolon provides ([POSIX Rationale, C.2.9.3](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)). Leave out the semicolon and the script stops with a syntax error, often reported many lines further down.

```show
title: "case tries each pattern in order"
text: "Step through backup-check from Task 4, run on notes.txt and with no argument."
simplifies: "case also does tilde, parameter and command expansion on the word and each pattern before matching; here they are plain text. A backup name, which matches the first pattern and goes on to the file tests, isn't drawn."
scene:
  type: lanes
  from: "bash-scripts-conditions, backup-check on srv1 (README run, Task 4)"
  lanes: [{notes: notes.txt}, {none: "(no argument)"}]
  slots: [{guard: "any name? [[ -n $f ]]"}, {p1: "backup name? *.tar.gz|…"}, {p2: "anything else: *)"}, {out: "what it prints, $?"}]
simulate:
  - caption: "The guard comes first. /srv/backup/notes.txt is not empty, so [[ -n $f ]] is true and || skips the usage group."
    pins: {now: guard}
    mark: {notes.guard: {text: "true: go on", tone: ok}}
  - caption: "case tries the first pattern, with its three alternatives. notes.txt ends in none of them, so this line doesn't match."
    pins: {now: p1}
    mark: {notes.p1: {text: no match, tone: muted}}
  - caption: "* matches anything: the catch-all. Its commands run, and the script prints NOT A BACKUP and exits 1."
    pins: {now: out}
    mark: {notes.p2: {text: match, tone: warn}, notes.out: {text: "NOT A BACKUP, exit 1", tone: bad}}
  - caption: "With no argument, $1 is empty, so the guard's test is false and || runs the group: the usage line on standard error (stderr), and exit 2. case is never reached."
    pins: {now: guard}
    mark: {none.guard: {text: "false: stop", tone: bad}, none.out: {text: "usage, exit 2", tone: bad}}
```

**Predict.** What does `backup-check ""` (an empty argument) print with the guard below, and what exit status does it give?

**Task 4.** Add the guard and the `case` above the `if`, so the script reads like this, then try it. The block rewrites the whole file (it is still executable from Task 3), then runs it on `notes.txt` and with no argument at all. Two new pieces in the guard: `>&2` sends the usage message to standard error, and `exit 2` is the status for "used wrongly". In the `case`, the backup line has no commands before `;;`, so a backup name simply goes on to the `if`:

```bash on:srv1
cat > /usr/local/bin/backup-check <<'EOF'
#!/bin/bash
# backup-check: say whether one backup file looks usable.
f=$1
[[ -n $f ]] || { echo "usage: backup-check FILE" >&2; exit 2; }

case $f in
  *.tar.gz | *.tgz | *.tar.zst) ;;          # a backup's name: go on
  *) echo "NOT A BACKUP $f"; exit 1 ;;
esac

if [[ ! -e $f ]]; then
  echo "MISSING $f"
  exit 1
elif [[ ! -s $f ]]; then
  echo "EMPTY $f"
  exit 1
else
  echo "OK $f"
fi
EOF
backup-check /srv/backup/notes.txt; echo "exit $?"
backup-check; echo "exit $?"
```

### What happened

```text
NOT A BACKUP /srv/backup/notes.txt
exit 1
usage: backup-check FILE
exit 2
```

`notes.txt` matched none of the backup patterns, so it fell through to `*)`: the script printed `NOT A BACKUP` and exited 1.

With no argument, `$1` is empty, so `[[ -n $f ]]` is false and `||` ran the group. The message went to standard error (stderr) because of `>&2`. Standard error is the second output stream every program has, meant for messages, so a usage message won't be mistaken for a result by a script reading the output. Then the script exited 2.

The three exit statuses now mean three things, the same split `grep` and `diff` use:

| Status | Means |
|---|---|
| 0 | all good |
| 1 | a problem was found |
| 2 | the script was used wrongly |

**Why keep 1 and 2 apart.** They go to different people. A 1 says the backups need attention, so the backup administrator should look. A 2 says whoever *called* the script made a mistake, so the backups may be perfectly healthy. A monitoring rule that merges them will one day wake somebody about a typing error. This split is the lesson's own advice, built on what grep and diff already do.

`backup-check ""` behaves exactly like no argument. There `$1` is set but empty, and `-n` doesn't tell the two apart.

```quiz
question: "backup-check is called with old.TGZ. What happens?"
choices:
  - text: "NOT A BACKUP: case patterns are case-sensitive, and *.tgz does not match .TGZ"
    correct: true
    why: "Glob patterns compare characters exactly unless the nocasematch shell option is on."
  - text: "It is treated as a backup because .TGZ is .tgz"
    why: "Without nocasematch, T and t are different characters to case."
  - text: "case looks at the file's content, finds gzip, and goes on"
    why: "case only matches text; it never opens the file (that is what file does)."
```

```quiz
question: "What does [[ -s $f ]] && echo ok || echo empty print if echo ok fails (say, stdout is closed)?"
choices:
  - text: "It tries echo empty as well, because || looks at the status of echo ok"
    correct: true
    why: "Each operator uses the status of the command just before it; a && b || c is not if/else."
  - text: "Nothing more: || only belongs to the [[ test"
    why: "&& and || have equal precedence and group left to right, so || sees the && list's status."
  - text: "It is a syntax error"
    why: "Chaining && and || is valid; it just doesn't mean either/or."
```

## Summary

- A condition in the shell is a command. Exit status 0 counts as yes, and anything else counts as no.
- The single bracket is an ordinary command, so an unquoted empty or spaced variable changes the question it is asked. Always put variables in double quotes there.
- You measured that an unquoted test for "not empty" says yes to an empty value, which is the opposite of the truth.
- The double bracket is part of bash's grammar. It does no word splitting, but a script that uses it must name bash on its first line, because plain sh does not promise it.
- Symbols such as > compare text, and letter operators such as -gt compare numbers. You fixed a disk alert that had mixed them up.
- An if chain stops at the first yes, so the order of the tests matters. You wrote a backup check that tells a missing file, an empty file and a good file apart.
- A case statement runs the first pattern that matches, so put the specific patterns first and the catch-all last.
- Your script now exits 0 for good, 1 for a problem and 2 for wrong use, so its caller doesn't have to read the text.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Exit status | The number from 0 to 255 a command ends with; 0 means success | A condition is a command |
| Builtin | A command built into bash, so no separate program has to start | Three spellings of one question |
| Keyword | A word of the shell's own language, which bash sees before it expands the line | Three spellings of one question |
| Unary operator | An operator that takes one value | Part 1 |
| Text comparison | Comparing character by character, as in a dictionary | Part 2 |
| Here-document | Lines in a script or at the prompt that are passed to a command as its input | Part 3 |
| Pattern | A glob that case compares with a piece of text | Part 4 |
| Catch-all | The last pattern of a case, which matches anything | Part 4 |
| Guard | A line at the top of a script that stops it when something it needs is missing | Part 4 |
| Standard error | The second output stream of every program, meant for messages | Part 4 |

## Verify

```console
labctl check bash-scripts-conditions
```

The **Checks** panel runs the same checks.

## Security lens

- An unquoted variable in `[ ]` can turn a test into its opposite: `[ -n $token ]` is true when the token is missing. Notice it: `grep -n '\[ .*\$[a-z]' script` finds tests to read twice, and ShellCheck (lab 5) warns about each one.
- A script that ignores a missing argument works on the wrong thing: `rm -rf "$dir/"*` with an empty `$dir` deletes from `/`. Stop it with a guard that exits before anything happens.
- Exit statuses are how monitoring learns of a problem. A check that prints a warning but exits 0 hides the problem from every tool that only reads the status.
- `[ 9 > 80 ]` writes a file. In a script that runs as root, a stray `>` in a test can create or truncate any file it names.

## Further consideration

1. `backup-check` decides "OK" from the size alone. What other cheap tests could tell a real backup from a file of the right size with the wrong content, and what would each cost on a large file?
2. Exit statuses 1 and 2 are a convention, not a rule. Where would a monitoring system need more than three values, and how could a script report them without new exit statuses?

## Reference

- [GNU Bash manual, Conditional Constructs](https://www.gnu.org/software/bash/manual/bash.html#Conditional-Constructs): `if`, `case`, `[[ ]]` with no word splitting or filename expansion, `==` pattern matching, `<` and `>` in the locale's order (Parts 2–4)
- [GNU Bash manual, Bash Conditional Expressions](https://www.gnu.org/software/bash/manual/bash.html#Bash-Conditional-Expressions): `-e`, `-f`, `-d`, `-s`, `-nt`, `-z`, `-n`, `-eq` … `-ge` (Concepts, Part 3)
- [GNU Bash manual, Bourne Shell Builtins: test](https://www.gnu.org/software/bash/manual/bash.html#index-test): `test` and `[`, the rules by number of arguments, exit status 2 for an error (Part 1)
- [GNU Bash manual, Lists of Commands](https://www.gnu.org/software/bash/manual/bash.html#Lists): `&&` and `||`, equal precedence, left to right (Part 4)
- [GNU Bash manual, Command Grouping](https://www.gnu.org/software/bash/manual/bash.html#Command-Grouping): `{ …; }` runs a list as one command; the braces need a space after `{` and a `;` or newline before `}` (Part 4)
- [GNU Bash manual, Exit Status](https://www.gnu.org/software/bash/manual/bash.html#Exit-Status): 0 as success, the status of the last command (Concepts, Part 3)
- [POSIX test](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html): `test` and `[` in the standard (Introduction); one argument is true if not null (Part 1)
- [GNU Bash manual, The Shopt Builtin](https://www.gnu.org/software/bash/manual/bash.html#The-Shopt-Builtin): `nocasematch` (Part 4 quiz)
- [grep(1)](https://man7.org/linux/man-pages/man1/grep.1.html): exit status 0, 1 and 2 (Part 4)
- [S. R. Bourne, "UNIX Time-Sharing System: The UNIX Shell"](https://archive.org/details/bstj57-6-1971): testing a command's returned value, the closing word of an if, case taking the first match with no overlap check, return codes steering control flow, the origin of the two list operators (Introduction, Concepts, Parts 3, 4 and its fold)
- [POSIX test, Rationale](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html): the existence test, why the double brackets were left out twice, the error-prone -a and -o operators, the double form as an extension (Introduction, Concepts, Part 1, Part 2 fold)
- [POSIX.1-2024 Rationale, Shell Command Language, C.2.9.3](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html): equal precedence of the two list operators; braces as reserved words (Part 4)
- [Debian Wiki, Shell](https://wiki.debian.org/Shell): Debian's system scripts on `#!/bin/sh`, Dash as `/bin/sh` and its standards compliance (Introduction)
- [Chet Ramey, "The Bourne-Again Shell"](https://aosabook.org/en/v1/bash.html): variable values are strings (Part 2)
- [David G. Korn, "ksh: An Extensible High Level Language"](https://www.usenix.org/publications/library/proceedings/vhll/full_papers/korn.ksh.a): the KornShell and its author at Bell Laboratories (Introduction)
