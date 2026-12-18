# Tests and conditions: test, [[ ]], if and case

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

### The operators you will use

| Question | Operator | Example |
|---|---|---|
| string empty / not empty | `-z S` / `-n S` | `[[ -z $name ]]` |
| strings equal / different | `=` (or `==`) / `!=` | `[[ $answer = yes ]]` |
| numbers compared | `-eq -ne -lt -le -gt -ge` | `[[ $used -gt 80 ]]` |
| file exists / regular file / directory | `-e` / `-f` / `-d` | `[[ -d /srv/backup ]]` |
| file has data (size above zero) | `-s` | `[[ -s $f ]]` |
| file newer than another | `-nt` | `[[ $f -nt /etc/hostname ]]` |
| not, and, or | `!`, `&&`, `\|\|` (only in `[[ ]]`) | `[[ -f $f && ! -s $f ]]` |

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

```show
title: "What [ receives from an unquoted variable"
text: "Step through bash expanding [ $v = \"office server\" ] before [ runs."
simplifies: "Only the steps that change this line are drawn; bash also does tilde, brace and arithmetic expansion, which leave it alone."
stage:
  nodes:
    line: {at: [40, 120], icon: "⌨", label: "the line you typed"}
    exp: {at: [250, 120], icon: "✂", label: "expansion + splitting"}
    test: {at: [460, 120], icon: "⚙", label: "[ builtin"}
    status: {at: [460, 240], icon: "🔢", label: "$?"}
  links:
    - line-exp
    - exp-test
    - test-status
tables:
  "words [ receives":
    columns: [n, word]
    rows: []
simulate:
  - caption: "bash reads the line. [ is not a keyword, so bash treats the rest as ordinary words, the same as for ls or echo."
    send: [{from: line, to: exp, label: "[ $v = \"office server\" ]", color: "#1c7ed6"}]
  - caption: "$v becomes office server. Because it is not inside quotes, word splitting cuts it at the space into two words. The quoted \"office server\" stays one word."
    tables: {"words [ receives": {set: [["1", office], ["2", server], ["3", "="], ["4", "office server"], ["5", "]"]]}}
  - caption: "[ gets four words before ]. A comparison needs exactly three (string, operator, string), so [ cannot make sense of it."
    send: [{from: exp, to: test, label: "4 words + ]", color: "#e8590c"}]
    ports: {test:exp: {text: "too many args", tone: bad}}
  - caption: "It prints an error and exits 2, which is not 0, so an if would take the else branch as if the answer were simply no."
    send: [{from: test, to: status, label: "2", color: "#c92a2a"}]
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

**Task 1.** Measure it. The block sets `nothing` to the empty string (`nothing=` with nothing after the `=`), runs the test unquoted and then quoted, and prints each exit status. Your answer is the number the **unquoted** test printed:

```bash on:srv1
nothing=
[ -n $nothing ]; echo "exit $?"
[ -n "$nothing" ]; echo "exit $?"
```

Type your answer line yourself, your answer in place of `STATUS`: `echo STATUS > /root/answers/n-unquoted`

### What happened

Unquoted, the empty variable vanished and left `[` with a single word, `-n`. By the one-word rule, a word that is not empty is true. `-n` is not empty, so the test said **0: yes, it is not empty**. That is the opposite of the truth.

Quoted, `[` got two words: `-n` and an empty string. Now it asked the real question, "is this string not empty?", and answered 1: no.

This is a real danger. A script that does `if [ -n $password ]` lets everyone through when the password is missing. The fix is always the same: inside `[ ]`, put every variable in double quotes.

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

<details class="deeper"><summary>Going deeper: what set -x shows for [[ ]]</summary>

Here is `set -x` showing `[[ $v = "office server" ]]`, with `v` still set to `office server`:

```text
+ [[ office server = \o\f\f\i\c\e\ \s\e\r\v\e\r ]]
```

There is one word on each side of `=`, and the test exits 0. The left side is printed bare, but it is still one word. The backslashes on the right are `set -x`'s way of showing that you quoted that side: every character is compared as plain text, not as a pattern (Part 4 explains patterns in `[[ ]]`).

</details>

The price is that `[[` only exists in bash, ksh and zsh. A script that uses it must start with `#!/bin/bash`, not `#!/bin/sh`, because `sh` only promises what POSIX describes, and POSIX has no `[[`.

### Text order is not number order

Two families of operators look alike and mean different things:

| Operator | Compares as | `9` against `80` |
|---|---|---|
| `<`, `>` | text, character by character, in the locale's sort order | `9` is after `8`, so `[[ 9 > 80 ]]` is **true** |
| `-lt`, `-gt` | whole numbers | `[[ 9 -gt 80 ]]` is false |

Text comparison works like a dictionary: it compares the first characters, and only looks further if they are the same. Measured on `srv1`:

| Test | Exit status | Why |
|---|---|---|
| `[[ 9 > 80 ]]` | 0 (true) | as text, `9` sorts after `8` |
| `[[ 100 > 80 ]]` | 1 (false) | as text, `1` sorts before `8` |
| `[[ 9 -gt 80 ]]` | 1 (false) | as numbers, 9 is smaller than 80 |

Text order is what `sort` uses for names, and it is right for names. For numbers you need `-gt`, or arithmetic `(( 100 > 80 ))`, which lab 4 teaches.

<details class="deeper"><summary>Going deeper: > inside plain [ ] writes a file</summary>

In plain `[ ]`, `>` is worse still: there it is a redirection, the same `>` that sends output to a file. `[ 9 > 80 ]` runs `[ 9 ]` (true, one non-empty word) and creates an empty file called `80` in the current directory. That is how a stray file named after a number turns up in a home directory.

</details>

```show
title: "Comparing 9 and 80 as text and as numbers"
text: "Step through [[ 9 > 80 ]] and [[ 9 -gt 80 ]] on the same two values."
simplifies: "Text comparison is shown on digits only; with letters the locale's collation order decides, which is not always plain character codes."
stage:
  nodes:
    a: {at: [60, 120], icon: "📏", label: "used=9"}
    cmp: {at: [280, 120], icon: "⚖", label: "[[ ]]"}
    b: {at: [500, 120], icon: "🔢", label: "limit=80"}
  links:
    - a-cmp
    - cmp-b
tables:
  "the comparison":
    columns: [operator, compares, result]
    rows: []
simulate:
  - caption: "With >, [[ compares text: the first characters, 9 and 8. 9 sorts after 8, so the answer is decided before the 0 is even looked at."
    send: [{from: a, to: cmp, label: "\"9\"", color: "#1c7ed6"}, {from: b, to: cmp, label: "\"8…\"", color: "#1c7ed6"}]
    tables: {"the comparison": {set: [[">", "\"9\" against \"8\"", "true: alert!"]]}}
    ports: {cmp:a: {text: "9 > 80 ?!", tone: bad}}
  - caption: "With -gt, [[ reads both sides as whole numbers: 9 against 80. 9 is not greater, so the exit status is 1."
    send: [{from: a, to: cmp, label: "9", color: "#2b8a3e"}, {from: b, to: cmp, label: "80", color: "#2b8a3e"}]
    tables: {"the comparison": {set: [["-gt", "9 against 80", "false: ok"]]}}
    ports: {cmp:a: {text: "9 < 80", tone: ok}}
  - caption: "Same two values, opposite answers. The table holds both rows: > said 9 is above the limit, -gt said it is not. For sizes, counts and percentages, use -gt and its family; keep < and > for sorting names."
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
text: "Step through backup-check on last week's empty file, one test at a time."
simplifies: "In the real shell each test asks the kernel for the file's details (whether it exists, its size) with one stat() system call; here each is drawn as one question."
stage:
  nodes:
    file: {at: [40, 130], icon: "📄", label: "empty backup, 0 bytes"}
    e: {at: [250, 40], icon: "❓", label: "-e exists?"}
    s: {at: [250, 220], icon: "❓", label: "-s has data?"}
    out: {at: [470, 130], icon: "📝", label: "output and $?"}
  links:
    - file-e
    - e-s
    - s-out
    - e-out
tables:
  "backup-check":
    columns: [test, answer, next]
    rows: []
simulate:
  - caption: "if [[ ! -e $f ]]: the file exists, so ! -e is false (exit 1). The then part is skipped."
    send: [{from: file, to: e, label: "stat", color: "#1c7ed6"}]
    tables: {"backup-check": {set: [["! -e", "no (it exists)", "try elif"]]}}
  - caption: "elif [[ ! -s $f ]]: its size is 0, so -s is false and ! -s is true (exit 0). This branch runs."
    send: [{from: e, to: s, label: "elif", color: "#1c7ed6"}]
    tables: {"backup-check": {set: [["! -s", "yes (0 bytes)", "run this branch"]]}}
  - caption: "The branch prints EMPTY and runs exit 1, so whatever called backup-check learns there is a problem. else is never reached."
    send: [{from: s, to: out, label: "EMPTY, exit 1", color: "#c92a2a"}]
    ports: {out:s: {text: "exit 1", tone: bad}}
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

`case` sorts one word into kinds by its shape, like a mail room sorting letters by the postcode on the envelope without opening them. The form is `case WORD in PATTERN) commands ;; … esac`. bash tries the patterns from top to bottom, runs the commands of the first one that matches, and stops.

| Piece | Meaning |
|---|---|
| `WORD` | the text to sort, here `$f` |
| `PATTERN)` | a glob pattern, with the same `*`, `?` and `[…]` as for file names; `*.tar.gz` means "anything ending in `.tar.gz`" |
| `;;` | ends that pattern's commands |
| `\|` | separates alternatives: `*.tgz \| *.tar.zst` matches either |
| `*)` | matches anything: the catch-all, placed last |
| `esac` | `case` backwards: closes it |

Patterns match the text only: nothing is looked up on disk. A file called `notes.tar.gz` that holds a shopping list would still match.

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

So use `&&` / `||` for one short action, such as a **guard**: a line at the top of a script that stops it when something it needs is missing. `[[ -n $f ]] || { …; exit 2; }` reads "`$f` is not empty, or else stop". Use `if` when you mean either/or. The braces `{ …; }` group several commands into one, so the `exit` belongs to the guard (the `;` before `}` is required).

```show
title: "case tries each pattern in order"
text: "Step through case $f in for /srv/backup/notes.txt."
simplifies: "case also does tilde, parameter and command expansion on the word and each pattern before matching; here they are plain text."
stage:
  nodes:
    word: {at: [40, 130], icon: "📄", label: "notes.txt"}
    p1: {at: [260, 40], icon: "🔍", label: "*.tar.gz|*.tgz|*.tar.zst"}
    p2: {at: [260, 220], icon: "🔍", label: "*"}
    act: {at: [480, 220], icon: "📝", label: "NOT A BACKUP, exit 1"}
  links:
    - word-p1
    - p1-p2
    - p2-act
simulate:
  - caption: "The first pattern has three alternatives. notes.txt ends in none of them, so this line does not match and its commands do not run."
    send: [{from: word, to: p1, label: "notes.txt", color: "#1c7ed6"}]
    ports: {p1:word: {text: "no match", tone: muted}}
  - caption: "* matches anything, so it is the catch-all. Its commands run: the script prints NOT A BACKUP and exits 1."
    send: [{from: p1, to: p2, label: "next pattern", color: "#1c7ed6"}, {from: p2, to: act, label: "match", color: "#c92a2a", at: 0.7}]
    ports: {p2:p1: {text: "match", tone: bad}}
  - caption: "A name such as office-2026-12-14.tar.gz would have matched the first line, whose commands are empty (;; at once), so the script would go on to the file tests."
    ports: {p1:word: {text: "backups match", tone: ok}}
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
- [POSIX test](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html): one argument is true if not null (Part 1)
- [GNU Bash manual, The Shopt Builtin](https://www.gnu.org/software/bash/manual/bash.html#The-Shopt-Builtin): `nocasematch` (Part 4 quiz)
- [grep(1)](https://man7.org/linux/man-pages/man1/grep.1.html): exit status 0, 1 and 2 (Part 4)
