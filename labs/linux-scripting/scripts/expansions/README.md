# Expansions and arrays: ${var#…}, $( ), $(( )) and declare -A

## Introduction

**What this lab is about, and the problem it solves.** Scripts spend much of their time on text: cutting a date out of a file name, doing sums with the result, and keeping lists and counts. The old way starts a separate program, such as `sed`, `cut`, `awk` or `expr`, for each small job. Bash can do these jobs itself with **expansions**, forms that bash rewrites into text before it runs the command, and with **arrays**, variables that hold many strings at once.

**The story so far.** The primer `bash-primer` tells how Stephen Bourne's shell made a file of commands into a program, and `bash-scripts-conditions` how it decides on exit statuses. Concepts below tells why Bourne's shell left string work to other programs. Most of this lab's forms came later, from David Korn's KornShell:

- **The shell's arithmetic.** The Bourne shell had none of its own. The authors of the Portable Operating System Interface (POSIX) standard wanted an arithmetic evaluator with functionality similar to the separate expr program, built into the shell ([POSIX Rationale, C.2.6.4](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)). Korn's team had already added a built-in named let for arithmetic, using a small subset of the C language's expressions ([Korn, ksh paper](https://www.usenix.org/publications/library/proceedings/vhll/full_papers/korn.ksh.a)), and the standard's form is derived from the KornShell's.
- **Arrays.** Korn's team added arrays to its shell while building a form-entry system, to handle columns of data on a screen ([Korn, ksh paper](https://www.usenix.org/publications/library/proceedings/vhll/full_papers/korn.ksh.a)).
- **Associative arrays.** Korn added them to the 1993 version of his shell, and kept the same notation as numbered arrays so that existing scripts would be easy to convert ([Korn, ksh paper](https://www.usenix.org/publications/library/proceedings/vhll/full_papers/korn.ksh.a)). Bash followed in version 4.0, whose source was released on 20 February 2009 ([Bash NEWS, 4.0](https://tiswww.case.edu/php/chet/bash/NEWS); [GNU download listing](https://ftp.gnu.org/gnu/bash/)).

**Where this lab fits.** This is lab 4 of a series of five: conditions (lab 1), arguments and loops (lab 2), functions and errors (lab 3), expansions and arrays (lab 4) and automation (lab 5). The text refers to them by these numbers. It follows `bash-scripts-functions-errors`; the next lab is `bash-scripts-automation`.

## Before you start

- `bash-scripts-functions-errors`: `set -euo pipefail`, functions and exit statuses.
- `bash-scripts-input-loops`: `"$@"`, `nullglob` and `while read -r`.
- `shell-files-expansion`: globs and the order of expansions.
- `bash-primer`: quoting and word splitting.

## Scenario

`backup-check` now says whether each backup is usable, but not how old it is. An old backup is nearly as bad as none.

The office also wants to know who keeps failing to log in. `/var/log/office/auth.log` has a line per login attempt, and someone at `198.51.100.7` has been trying `root` and `admin`.

In this lab bash does the text work itself. It cuts dates out of names, does the arithmetic, and counts with arrays, with no `sed`, `cut` or `awk` in sight.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

The lab starts with lab 3's scripts: `backup-check` in functions with `set -euo pipefail` and `-o REPORT`, and `user-report`. Open a terminal on `srv1`; you are `root`.

**What's real here.** Both nodes are containers: small Linux systems that share one virtual machine. Nothing in this lab depends on that: bash and `date` behave exactly as on any Debian 13 server. Three things stand in for real life:

- **The backups.** The files in `/srv/backup` are tiny archives made when the lab starts, named after the days before that start (yesterday, the day before, three days and nine days ago). So your dates will differ from the outputs printed here, which were measured on 15 December 2026. Run on the day the lab starts, the ages (1, 2, 3 and 9 days) come out the same.
- **The log.** `auth.log` is an invented log of 11 lines in a simple `user=… from=…` format, made for this lab. A real Debian server records Secure Shell (SSH) logins in the systemd journal, in a different format (the Security lens shows where). `198.51.100.7` comes from a block of addresses that Request for Comments (RFC) 5737 reserves for documentation and examples.
- **The cards.** The animated cards are drawings of what bash does with the text, not recordings.

## Concepts for this lab

### Expansion is bash rewriting your words

Before a command runs, bash replaces parts of the line with something else (`shell-files-expansion` showed the order). Three kinds do the work in this lab:

| Kind | Looks like | Replaced by |
|---|---|---|
| parameter expansion | `${name…}` | a variable's value, maybe trimmed or changed on the way |
| command substitution | `$(command)` | what the command printed, with trailing newlines removed |
| arithmetic expansion | `$((expression))` | the value of a whole-number calculation |

So `echo "today is $(date +%F)"` becomes `echo "today is 2026-12-15"` before `echo` ever runs.

**Why the shell rewrites instead of computing.** The authors of the POSIX standard describe the shell as traditionally a *macro language* ([POSIX Rationale, C.2.6.4](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)). In this lesson's words, a macro language works like a mail merge. The letter has blanks, the blanks are filled in, and only then does anyone read it. This makes it easy to build a command out of parts. It also explains the shell's best-known danger: once the text is filled in, nothing marks which words came from you and which came from a file name.

All three can sit inside double quotes, and should when the result may contain spaces: `"$(date +%F)"`. Without quotes the result is split at spaces into separate words (the primer, `bash-primer`, shows how). The older backquote form `` `date +%F` `` does the same as `$( )` but can't be nested without backslashes.

**Why there are two spellings.** The backquote form is the older one. Its rules for backslashes were inconsistent, and it could not hold some perfectly valid scripts, such as one that itself contains a backquote. The newer form can hold any valid script. POSIX keeps the old form but does not recommend it for new work that nests commands or embeds complex scripts ([POSIX Rationale, C.2.6.3](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)). You will still meet it in old scripts, so learn to read it, and write the new one.

### Parameter expansion: trimming without a program

These forms read a variable and give back a changed copy. The variable itself is untouched.

The patterns are the same globs as for file names: `*` matches any run of characters, and `[. ]` matches one dot or one space. Bash compares the pattern with the start or the end of the value and cuts off what matches.

**Why these forms were added.** The Bourne shell could join strings and match patterns, and little else. For anything more, its author expected you to start a string-processing program and capture what it printed ([Bourne 1978](https://archive.org/details/bstj57-6-1971)). Starting a program just to cut a few letters off a name is a lot of work for a small result. David Korn says that newer scripts needed more string handling inside the shell for exactly this reason: to start fewer processes ([Korn, ksh paper](https://www.usenix.org/publications/library/proceedings/vhll/full_papers/korn.ksh.a)).

Every extra process costs something, and the cost grows with the number of names.

Measured on `srv1` with `p="/srv/backup/office-2026-12-06 copy.tar.gz"`:

| Form | Removes or gives | Result |
|---|---|---|
| `${p#*/}` | the **shortest** match of `*/` from the **start** | `srv/backup/office-2026-12-06 copy.tar.gz` |
| `${p##*/}` | the **longest** match from the start: the folder | `office-2026-12-06 copy.tar.gz` |
| `${p%/*}` | the shortest match of `/*` from the **end**: the name | `/srv/backup` |
| `${p%.*}` | the shortest `.*` from the end: the last extension | `/srv/backup/office-2026-12-06 copy.tar` |
| `${p%%.*}` | the longest `.*` from the end: every extension | `/srv/backup/office-2026-12-06 copy` |
| `${p// /_}` | every space replaced by `_` (`/` once would replace the first only) | `/srv/backup/office-2026-12-06_copy.tar.gz` |
| `${#p}` | the length in characters | `41` |
| `${dir:-/srv/backup}` | the value, or `/srv/backup` if `dir` is unset or empty | `/srv/backup` |

Read the first row slowly. `*/` means "anything, then a slash". From the start of `p`, the shortest text that fits is the first `/` alone, so only that goes. The longest (`##`) is everything up to the last `/`, which is the whole folder.

A way to remember which is which: on a United States keyboard `#` is left of `$` and `%` is right of it, so `#` trims the left, `%` the right. One sign is the shortest match, two the longest.

**What the trimming forms can't do.** They only cut from one end, and they never complain. If the pattern doesn't match, you get the value back unchanged, with no error and no warning. So a name that lacks the shape you expected passes straight through to the next line of your script, and the mistake appears later, somewhere else. When the shape matters, test it first.

## Part 1 — Cutting a name apart with `#` and `%`

### The idea

The date of each backup is in its name: `office-2026-12-14.tar.gz`. One way to get it out is `echo "$name" | cut -d- -f2-4 | cut -d. -f1`, which starts two programs per file.

Parameter expansion does it inside bash, in two cuts. Remove what comes before the date, then remove what comes after it.

**When the pipeline is still the better choice.** If you are processing the *lines of a file* rather than one value at a time, a single program that reads the whole file is simpler than a shell loop that cuts up each line. Use these forms for names and settings your script already holds in a variable. Use text tools for streams of text.

### How it works

Take `name=office-2026-12-14.tar.gz`:

1. **Cut the front.** `date=${name#*-}` removes the shortest start that matches `*-` ("anything, then a dash"). That is `office-`, which leaves `2026-12-14.tar.gz`. (With `##` it would remove up to the *last* `-`, leaving `14.tar.gz`.)
2. **Cut the back.** `date=${date%%[. ]*}` removes the longest end that matches `[. ]*`: a dot or a space, then anything. The longest such end starts at the first dot, so `.tar.gz` goes and `2026-12-14` is left. For `office-2026-12-06 copy.tar.gz` the first match starts at the space, so ` copy.tar.gz` goes too.

A first cut, `${path##*/}`, removes the folder when the script is given a full path. The card follows all three.

```show
title: "Trimming office-2026-12-14.tar.gz down to its date"
text: "Step through the three cuts backup-age makes to each path. Each row is one expansion and the text it leaves."
simplifies: "How bash searches for the shortest or longest match is left out; the table shows only the match it picks. The start row shortens the folder to … to fit."
scene:
  type: table
  from: "bash-scripts-expansions README run (backup-age, bash 5.2 on srv1)"
tables:
  "the value so far":
    columns: [step, expansion, cut off, left]
    rows:
      - [start, "$path", "-", "…/office-2026-12-14.tar.gz"]
simulate:
  - caption: "path holds the full name of one backup, /srv/backup/office-2026-12-14.tar.gz, as the glob /srv/backup/*.tar.gz gave it."
    mark: {"the value so far": {start: {left: info}}}
  - caption: "Cut the folder: ## with */ removes the longest start that ends in a slash, the whole /srv/backup/."
    tables: {"the value so far": {set: [["1", "${path##*/}", /srv/backup/, office-2026-12-14.tar.gz]]}}
    mark: {"the value so far": {"1": {left: info}}}
  - caption: "Cut the front: one # with *- removes the shortest start that ends in a dash, just office-. With ## it would cut up to the last dash and leave 14.tar.gz."
    tables: {"the value so far": {set: [["2", "${name#*-}", office-, 2026-12-14.tar.gz]]}}
    mark: {"the value so far": {"2": {left: info}}}
  - caption: "Cut the back: %% with [. ]* removes the longest end that starts with a dot or a space, .tar.gz. What is left is the date, and no program was started to get it. backup-age printed office-2026-12-14.tar.gz: 2026-12-14."
    tables: {"the value so far": {set: [["3", "${date%%[. ]*}", .tar.gz, 2026-12-14]]}}
    mark: {"the value so far": {"3": {left: ok}}}
```

**Predict.** What does `${name#*-}` leave of `hr-2020-01-01.tar.zst`? And what would `${name##*-}` leave?

**Task 1.** Write `/usr/local/bin/backup-age`, which prints each backup's name and the date in it, and try it on a real backup and an invented path:

```bash on:srv1
cat > /usr/local/bin/backup-age <<'EOF'
#!/bin/bash
# backup-age: print the date in each backup's name.
# usage: backup-age FILE...
set -euo pipefail

for path in "$@"; do
  name=${path##*/}       # strip the folder: office-2026-12-14.tar.gz
  date=${name#*-}        # strip up to the first -: 2026-12-14.tar.gz
  date=${date%%[. ]*}    # strip from the first dot or space: 2026-12-14
  echo "$name: $date"
done
EOF
chmod 755 /usr/local/bin/backup-age
backup-age /srv/backup/*.tar.gz /x/hr-2020-01-01.tar.zst
```

| Line | What it does |
|---|---|
| `cat > … <<'EOF'` … `EOF` | writes the script exactly as typed (a quoted here-document, as in lab 3) |
| `for path in "$@"` | loops over the arguments, each kept whole even with a space in it |
| the three `name=` / `date=` lines | the three cuts from the card |
| `chmod 755 …` | makes the script executable by everyone (`rwxr-xr-x`) |
| `backup-age /srv/backup/*.tar.gz /x/hr-2020-01-01.tar.zst` | runs it on the four real backups (the glob expands to their names) and one path that doesn't exist |

### What happened

```text
office-2026-12-06 copy.tar.gz: 2026-12-06
office-2026-12-12.tar.gz: 2026-12-12
office-2026-12-13.tar.gz: 2026-12-13
office-2026-12-14.tar.gz: 2026-12-14
hr-2020-01-01.tar.zst: 2020-01-01
```

Each line is the name after the first cut, a colon, and the date after the other two. Four lines are the real backups; the fifth is the invented path.

Nothing read the files. `/x/hr-2020-01-01.tar.zst` doesn't exist, and parameter expansion doesn't care, because it only works on text.

The patterns did the right thing for the name with a space and for the other prefix, `hr-`. They describe the shape ("up to the first -", "from the first dot or space") instead of counting characters. `${name##*-}` would have left `01.tar.zst`, the part after the last dash.

**Why shape beats position.** A script that takes "characters 8 to 17" works until the office opens a second branch whose name is one letter longer. Then it prints dates that are almost right, which is worse than an error. Describing the shape means the name in front can change length freely. What it can't survive is a new kind of name, such as a prefix that contains a dash itself, and that is worth a test of its own.

```quiz
question: "f=report.final.txt. What is ${f%.*}?"
choices:
  - text: "report.final"
    correct: true
    why: "One % removes the shortest match of .* from the end, which is .txt."
  - text: "report"
    why: "That is ${f%%.*}: two % remove the longest match, from the first dot."
  - text: "txt"
    why: "That is ${f##*.}: removing the longest start up to the last dot."
```

## Part 2 — `$( )` and `$(( ))`: output and arithmetic

### The idea

"How many days old?" is today minus the backup's date. But dates can't be subtracted as text.

The `date` command solves that. It turns any date into one number: the **seconds since 1970-01-01 UTC** (Coordinated Universal Time), called the Unix time. Two such numbers can be subtracted. `$( )` brings each number into the script, and `$(( ))` does the subtraction and the division.

**Why count seconds from 1970?** A single running number makes "how long between these two moments" a plain subtraction, with no months of different lengths to worry about. Unix systems count from the start of 1 January 1970 in UTC, a moment called the Epoch ([time(7)](https://man7.org/linux/man-pages/man7/time.7.html)).

POSIX requires that every day, as counted in seconds since the Epoch, is accounted for by exactly 86,400 seconds, so the count has no place for the extra leap seconds that are added to UTC now and then ([POSIX, Seconds Since the Epoch](https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap04.html#tag_04_19)). That is what makes the division in this script safe in UTC.

### How it works

**Getting the number.** `date -d 2026-12-14 +%s` means "describe the date 2026-12-14 (`-d`), in the format `%s`, seconds since 1970". Without `-d`, `date +%s` gives the seconds for now.

`$(date +%s)` runs `date` in a subshell (a copy of the shell started for the job). It puts what `date` printed in place of the `$( )`, minus the trailing newline (bash manual, "Command Substitution"). Measured: `date -d 2026-12-14 +%s` printed `1797206400`, midnight of that day in UTC, the container's time zone.

**Doing the sum.** `$(( … ))` evaluates whole-number arithmetic: `+ - * / %` and `**` for powers. Variables are named without `$` (bash manual, "Shell Arithmetic"). Measured: `$(( 7 / 2 ))` is `3`, `$(( 7 % 2 ))` is `1`, `$(( 2**10 ))` is `1024`.

Division throws the remainder away. That is what you want for "whole days old": 1 day and 17 hours is 1.

**No decimals at all.** The shell's arithmetic follows the C language's rules ([POSIX Rationale, C.2.6.4](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)), and in C integer division drops the remainder. So an average or a percentage loses its fraction without a word. Multiply before you divide, or use another tool when the fraction matters.

```mermaid
flowchart TD
  A["$(date +%s): now in seconds"] --> C["$(( (today - day) / 86400 ))"]
  B["$(date -d 2026-12-14 +%s): that midnight"] --> C
  C --> D["whole days: the remainder is dropped"]
```

A day has 24 × 60 × 60 = 86400 seconds, which is the number the script divides by.

<details class="deeper"><summary>Going deeper: when a day isn't 86,400 seconds long</summary>

In UTC the division is exact. In a time zone with summer time, two days a year break it: one local day has 23 hours, and another has 25. Suppose the server's clock is set to such a zone. The time from one local midnight to the next is then 82,800 seconds on the short day, and dividing by 86,400 gives 0 whole days instead of 1. For the first hour after that midnight, the age comes out one too low.

This is ordinary arithmetic rather than something the lab measured. It is one reason many administrators keep servers on UTC. If a server must use local time, you can ask date for both moments in UTC, and the problem goes away.

</details>

```show
title: "Working out a backup's age"
text: "Step through days=$(( (today - $(date -d \"$date\" +%s)) / 86400 )) for 2026-12-14."
simplifies: "The numbers are the ones measured when this lab was written, on 15 December 2026 at 17:21 UTC; yours depend on when you run it."
stage:
  nodes:
    date: {at: [40, 130], icon: "⚙", label: "date -d … +%s"}
    sub: {at: [260, 130], icon: "📥", label: "$( )"}
    math: {at: [480, 130], icon: "🧮", label: "$(( ))"}
  links:
    - date-sub
    - sub-math
tables:
  "values":
    columns: [name, value]
    rows:
      - [today, "1797355273"]
simulate:
  - caption: "today was read once, before the loop: 1797355273 seconds. Now $(date -d \"$date\" +%s) runs date in a subshell. It prints midnight of 2026-12-14 in seconds, and $( ) puts that text into the expression."
    send: [{from: date, to: sub, label: "1797206400", color: "#1c7ed6"}]
    tables: {"values": {set: [[day, "1797206400"]]}}
  - caption: "Inside $(( )), today - day is 148873 seconds: one day and about 17 hours."
    send: [{from: sub, to: math, label: "today - day", color: "#1c7ed6"}]
    tables: {"values": {set: [["today - day", "148873"]]}}
  - caption: "Dividing by 86400, the seconds in a day, gives 1: whole-number division drops the 17 hours. The script prints 1 days old."
    tables: {"values": {set: [[days, "1"]]}}
    ports: {math:sub: {text: "1 days old", tone: ok}}
```

**Predict.** The empty backup is named after the day before yesterday. Will `backup-age` say it is 2 days old, or 1?

**Task 2.** Add the age: one line before the loop and two changed lines in it:

```bash on:srv1
cat > /usr/local/bin/backup-age <<'EOF'
#!/bin/bash
# backup-age: print the date in each backup's name and how many days old it is.
# usage: backup-age FILE...
set -euo pipefail

today=$(date +%s)                 # now, in seconds since 1970-01-01 UTC

for path in "$@"; do
  name=${path##*/}       # strip the folder: office-2026-12-14.tar.gz
  date=${name#*-}        # strip up to the first -: 2026-12-14.tar.gz
  date=${date%%[. ]*}    # strip from the first dot or space: 2026-12-14
  days=$(( (today - $(date -d "$date" +%s)) / 86400 ))
  echo "$name: $date, $days days old"
done
EOF
backup-age /srv/backup/*.tar.gz
```

| New line | What it does |
|---|---|
| `today=$(date +%s)` | reads the clock once and keeps "now" in seconds |
| `days=$(( (today - $(date -d "$date" +%s)) / 86400 ))` | the backup's midnight in seconds, subtracted from now, divided into whole days |
| `echo "$name: $date, $days days old"` | the line now ends with the age |

The file keeps its mode from Task 1, so no `chmod` is needed this time.

### What happened

```text
office-2026-12-06 copy.tar.gz: 2026-12-06, 9 days old
office-2026-12-12.tar.gz: 2026-12-12, 3 days old
office-2026-12-13.tar.gz: 2026-12-13, 2 days old
office-2026-12-14.tar.gz: 2026-12-14, 1 days old
```

These were measured on 15 December, so the backup dated 14 December is 1 day old and the empty one, dated 13 December, is 2. Your dates differ, but on the day the lab starts your ages are the same: 9, 3, 2 and 1.

Each age is counted from midnight of the date in the name. The hours since midnight today are the remainder, which the division always drops, so the answer is whole days. `today` is read once, before the loop, so every file is measured against the same moment.

**Why read the clock only once.** A script that asks for the time again on each pass measures every file against a slightly different "now". Most days that makes no difference. Run it across midnight, though, and the first half of the list is judged by yesterday's date and the second half by today's, so two files of the same age get different answers. Reading the clock once gives you a report that describes a single moment.

Inside `$(( ))`, `today` needs no `$`. `$(date …)` still does, because it is a command substitution, and bash expands it first.

A name with no date in it, such as `notes.tar.gz`, makes `date -d` fail (`date: invalid date ‘notes’`).

The empty answer leaves `(today - ) / 86400`, bash stops with `syntax error: operand expected`, and nothing is printed for that name (measured with bash 5.2 on srv1). `set -e` is not what stops it: the exit status was even 0, so a script that calls `backup-age` can't tell it failed. A check such as `[[ $date =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || continue` before the arithmetic would skip such names.

```quiz
question: "Why is today=$(date +%s) set once, before the loop, rather than inside it?"
choices:
  - text: "So every backup is measured against the same moment, and date runs once instead of once per file"
    correct: true
    why: "Each $( ) starts a subshell and a program; reading the clock once is faster and consistent."
  - text: "Because $( ) is not allowed inside a for loop"
    why: "Command substitution works anywhere; the loop already uses $(date -d …)."
  - text: "Because arithmetic can't use a variable set in the same loop"
    why: "Variables set earlier in the loop body are visible to $(( )) at once."
```

## Part 3 — Indexed arrays: a list that keeps its spaces

### The idea

With no arguments, `backup-age` should look at every backup, then say how many there are and which is newest.

Lab 2 put such a list in the positional parameters (`$1`, `$2`, …) with `set --`. But a script has only one set of those. An **indexed array** is a variable that holds a numbered list of strings, as many as you like. Each string is kept whole, spaces included. Picture a numbered row of boxes, one name in each, counting from 0.

**The problem arrays solve.** Without them, people put a list into one string with spaces between the items, and rely on the shell to split it again. That works until an item contains a space. At that point no quoting can save you, because the string no longer records which spaces separate items and which belong to a name. An array keeps each item apart, so the question never comes up. Google's shell style guide recommends arrays over strings for lists of arguments for this reason ([Google Shell Style Guide](https://google.github.io/styleguide/shellguide.html)).

**What they can't hold.** Bash's arrays are simple by design: an element is a string, and it can't be another array ([Ramey, "The Bourne-Again Shell"](https://aosabook.org/en/v1/bash.html)). A list of servers is fine. A list of servers that each have a list of disks is a sign that the job has outgrown the shell.

### How it works

| Write | Means | Measured on the four backups |
|---|---|---|
| `files=(/srv/backup/*.tar.gz)` | fill the array from a glob, one element per name | |
| `"${files[@]}"` | every element, each its own word (like `"$@"`) | 4 words |
| `${files[@]}` (no quotes) | every element, then split at spaces | 5 words: the copy splits |
| `${#files[@]}` | how many elements | `4` |
| `${files[0]}`, `${files[-1]}` | the first, the last (negative counts from the end) | `…06 copy.tar.gz`, `…14.tar.gz` |
| `files+=(x)` | add an element at the end | |

The glob sorts the names, and these names start with the date after `office-`, so the last is the newest. `declare -p files` prints the whole array, numbered, which is the quickest way to see what it holds.

```show
title: "Filling an array from a glob"
text: "Step through files=(/srv/backup/*.tar.gz) and the three ways the script reads the array."
simplifies: "The four elements are the backups of the README run, drawn without their folder, /srv/backup/, which each element really starts with; an array can hold any number."
scene:
  type: table
  from: "bash-scripts-expansions README run (backup-age, bash 5.2 on srv1)"
tables:
  "files":
    columns: [index, element]
    rows: []
simulate:
  - caption: "The glob expands to four names in sorted order, and ( ) stores each one as an element, numbered from 0. The name with a space stays one element."
    tables: {"files": {set: [["0", "office-2026-12-06 copy.tar.gz"], ["1", "office-2026-12-12.tar.gz"], ["2", "office-2026-12-13.tar.gz"], ["3", "office-2026-12-14.tar.gz"]]}}
    mark: {"files": {"0": {element: warn}}}
  - caption: "In quotes, \"${files[@]}\" hands the loop four words, one per element, exactly as \"$@\" does for arguments. Without the quotes, ${files[@]} gave 5 words: the copy's name split at its space."
    mark: {"files": {"0": ok, "1": ok, "2": ok, "3": ok}}
  - caption: "${#files[@]} is 4, the number of elements. ${files[-1]} counts from the end: index 3, the newest backup, because these names sort by date."
    mark: {"files": {"0": null, "1": null, "2": null, "3": info}}
  - caption: "The summary line is built from those two: 4 backups, newest: office-2026-12-14.tar.gz."
    mark: {"files": {"3": ok}}
```

**Predict.** If `/srv/backup` had no `*.tar.gz` files, what would `${#files[@]}` be with `nullglob` on? And without it?

**Task 3.** Let `backup-age` work on every backup when it is given none, and end with a summary line:

```bash on:srv1
cat > /usr/local/bin/backup-age <<'EOF'
#!/bin/bash
# backup-age: print the date in each backup's name and how many days old it is.
# usage: backup-age [FILE...]   (no FILE: every *.tar.gz in /srv/backup)
set -euo pipefail

today=$(date +%s)                 # now, in seconds since 1970-01-01 UTC

if [[ $# -gt 0 ]]; then
  files=("$@")
else
  shopt -s nullglob
  files=(/srv/backup/*.tar.gz)
  shopt -u nullglob
fi
if [[ ${#files[@]} -eq 0 ]]; then echo "no backups"; exit 1; fi

for path in "${files[@]}"; do
  name=${path##*/}       # strip the folder: office-2026-12-14.tar.gz
  date=${name#*-}        # strip up to the first -: 2026-12-14.tar.gz
  date=${date%%[. ]*}    # strip from the first dot or space: 2026-12-14
  days=$(( (today - $(date -d "$date" +%s)) / 86400 ))
  echo "$name: $date, $days days old"
done
if [[ $# -eq 0 ]]; then echo "${#files[@]} backups, newest: ${files[-1]##*/}"; fi
EOF
backup-age
```

| New lines | What they do |
|---|---|
| `files=("$@")` | with arguments: copy them into the array |
| `shopt -s nullglob` … `shopt -u nullglob` | without: fill the array from the glob, with `nullglob` on so no match gives no element |
| `if [[ ${#files[@]} -eq 0 ]] …` | stop with `no backups` and status 1 if the array is empty |
| `for path in "${files[@]}"` | the loop now walks the array instead of `"$@"` |
| the last `if` | with no arguments, print the count and the newest name |

### What happened

```text
office-2026-12-06 copy.tar.gz: 2026-12-06, 9 days old
office-2026-12-12.tar.gz: 2026-12-12, 3 days old
office-2026-12-13.tar.gz: 2026-12-13, 2 days old
office-2026-12-14.tar.gz: 2026-12-14, 1 days old
4 backups, newest: office-2026-12-14.tar.gz
```

The same four lines as Task 2, and this time without any arguments: the script found the backups itself. The last line adds up the list: 4 elements, and the last one is the newest.

`files=("$@")` copies the arguments into the array, so the rest of the script has one list to work with, wherever it came from. `${files[-1]##*/}` combines two expansions: the last element, then its folder trimmed.

The Predict: with `nullglob` on, a glob that matches nothing disappears, so the array is empty and `${#files[@]}` is 0. Without it, bash leaves the unmatched pattern as it is, so the array would hold one element, the text `/srv/backup/*.tar.gz` itself (bash manual, "Filename Expansion").

**Why "one" is the worse answer.** Zero is easy to test for, and it is true. One looks like a backup exists. The script would go on to cut a date out of the pattern's own text, find a star where a date should be, and fail in a line that has nothing to do with the real problem, which is an empty folder.

The empty-array guard comes before the loop for a reason. In `${files[-1]}`, a negative index counts back from the end, so minus one means the last element (bash manual, "Arrays"), and an empty array has none.

What bash does then depends on its version and settings, and with `set -u` a non-interactive shell stops on an unset reference. A check that crashes says less than one that says "no backups".

```quiz
question: "files=(\"a b.tar.gz\" c.tar.gz). How many times does for f in ${files[@]} (no quotes) run its body?"
choices:
  - text: "3 times: a, b.tar.gz and c.tar.gz"
    correct: true
    why: "Unquoted, the elements go through word splitting, just like unquoted $@; measured with the real backups, 4 names gave 5 words."
  - text: "2 times, one per element"
    why: "That is \"${files[@]}\", with the quotes."
  - text: "Once, with everything joined"
    why: "That would be \"${files[*]}\", quoted with *."
```

## Part 4 — Associative arrays: counting by name

### The idea

"How many failed logins per user?" needs a counter for each user, and you don't know the users in advance.

An **associative array** is a variable that maps strings, called keys, to strings, called values: `failed[bob]=2`. Picture a row of labeled jars instead of numbered boxes: each user gets a jar the first time they show up.

Bash has had them only since version 4.0, so a script that uses them fails on a machine with an older bash ([Bash NEWS, 4.0](https://tiswww.case.edu/php/chet/bash/NEWS)). The plain POSIX shell has no arrays of either kind.

It must be declared with `declare -A`. Without that, bash treats `failed[bob]` as an indexed array, and reads the word `bob` as an arithmetic expression (an unset variable, so 0). Measured without it: `failed[bob]=2; failed[root]=3` left one element, `[0]="3"`. Both users landed in box 0, and root overwrote bob.

**Why bash doesn't simply guess.** The two kinds share one notation, so the brackets alone can't tell bash whether the word inside is a name or a sum to work out. Numbered arrays came first, so that is the meaning you get when you say nothing.

The mistake is a nasty one: no error appears, the script finishes normally, and every counter has been poured into the same box. If a report shows only one name with a suspiciously large total, look for a missing declaration.

### How it works

Each log line looks like `2026-12-14T08:01:12 login failed user=bob from=192.168.1.20`. For each line the script:

1. skips it unless it contains ` login failed ` (a `[[ == ]]` pattern from lab 1);
2. cuts out the user with two expansions: `${line##*user=}` (everything after `user=`), then `${user%% *}` (up to the first space);
3. adds one: `failed[$user]=$(( ${failed[$user]:-0} + 1 ))`. `:-0` gives 0 for a user not seen yet, which `set -u` would otherwise stop on.

The keys come back with `"${!failed[@]}"`, but the manual gives them no order. Measured, keys added as `bob`, `root`, `eve` came back as `bob eve root`. So the script also keeps an indexed array, `order`, and appends a user to it only when that user is new.

**Why there is no order.** You asked for a table that finds an entry by its name, and that is all it promises. A telephone directory is sorted for the reader's benefit; a cloakroom hands back your coat by ticket number and doesn't care who came first. The lab's second array is the visitors' book kept beside the cloakroom. If you would rather have the names sorted or ranked, print them all and let the sort program do it.

```show
title: "Counting failed logins in an associative array"
text: "Step through log-summary reading the 11 lines of auth.log: a counter per user in failed[ ], and each user once in order, the order they first failed."
simplifies: "Several log lines go by in some steps; each line is shown with its time and event only. The checks and the arithmetic are as in the script."
scene:
  type: table
  from: "bash-scripts-expansions README run (log-summary, bash 5.2 on srv1)"
tables:
  "line read":
    columns: [lines, log entry]
    rows:
      - [now, "-"]
  "failed":
    columns: [key (user), value (count)]
    rows: []
  "order":
    columns: [index, user]
    rows: []
simulate:
  - caption: "Line 1 is a good login for alice. The [[ == ]] pattern looks for \" login failed \" and doesn't match, so continue skips the line: alice gets no counter."
    tables: {"line read": {set: [[now, "1: 07:58:02 login ok alice"]]}}
    mark: {"line read": {now: muted}}
  - caption: "Line 2 is a failure for bob. ${failed[bob]:-0} is 0, so bob is new: he goes into order, and his counter becomes 1."
    tables: {"line read": {set: [[now, "2: 08:01:12 failed bob"]]}, "failed": {set: [[bob, "1"]]}, "order": {set: [["0", bob]]}}
    mark: {"line read": {now: warn}}
  - caption: "Line 3 is bob again: his counter goes to 2. He is not new, so order doesn't change. Line 4, a good login for bob, is skipped."
    tables: {"line read": {set: [[now, "3-4: 08:01 failed, ok bob"]]}, "failed": {set: [[bob, "2"]]}}
  - caption: "Lines 5 to 8 come from 198.51.100.7, the outside address: three failures for root and one for admin. Each is a new key the first time, and goes into order."
    tables: {"line read": {set: [[now, "5-8: 09:14 root, admin"]]}, "failed": {set: [[root, "3"], [admin, "1"]]}, "order": {set: [["1", root], ["2", admin]]}}
    mark: {"failed": {root: bad, admin: bad}}
  - caption: "Line 9 is a good login for carol; line 10 her one failure, so she is new. Line 11 is admin's second failure."
    tables: {"line read": {set: [[now, "9-11: carol, admin"]]}, "failed": {set: [[carol, "1"], [admin, "2"]]}, "order": {set: [["3", carol]]}}
  - caption: "The loop over order prints each count in first-failed order: bob 2, root 3, admin 2, carol 1, then total 8. The keys of failed[ ] alone come back in no set order."
    tables: {"line read": {set: [[now, "end of file"]]}}
    mark: {"line read": {now: ok}, "order": {"0": ok, "1": ok, "2": ok, "3": ok}}
```

**Predict.** `auth.log` has 11 lines. Read it with `cat /var/log/office/auth.log`: how many failed logins will `log-summary` count for `root`, and in total?

**Task 4.** Write `/usr/local/bin/log-summary`. It reads `/var/log/office/auth.log` unless you give it another log as its first argument:

```bash on:srv1
cat > /usr/local/bin/log-summary <<'EOF'
#!/bin/bash
# log-summary: count the failed logins per user in an authentication log.
# usage: log-summary [LOG]   (default /var/log/office/auth.log)
set -euo pipefail

log=${1:-/var/log/office/auth.log}
declare -A failed=()   # user -> number of failed logins
order=()               # each user once, in the order they first failed
total=0

while read -r line; do
  [[ $line == *" login failed "* ]] || continue
  user=${line##*user=}   # everything after the last user=
  user=${user%% *}       # up to the first space
  if [[ -z ${failed[$user]:-} ]]; then order+=("$user"); fi
  failed[$user]=$(( ${failed[$user]:-0} + 1 ))
  total=$((total + 1))
done < "$log"

for user in "${order[@]}"; do
  echo "$user ${failed[$user]}"
done
echo "total $total"
EOF
chmod 755 /usr/local/bin/log-summary
log-summary
```

| Line | What it does |
|---|---|
| `log=${1:-/var/log/office/auth.log}` | the first argument, or the default log if there is none |
| `declare -A failed=()` | an empty associative array: user → count |
| `order=()` | an empty indexed array: each user once |
| `while read -r line; do … done < "$log"` | reads the log one line at a time (`-r`: backslashes stay as they are) |
| `[[ … ]] \|\| continue` | skips every line that isn't a failed login |
| `if [[ -z ${failed[$user]:-} ]] …` | `-z` is true for an empty value: no counter yet, so the user is new and goes into `order` |
| `for user in "${order[@]}"` | prints the counts in first-seen order, then the total |

### What happened

```text
bob 2
root 3
admin 2
carol 1
total 8
```

The counts add up: 2 + 3 + 2 + 1 = 8 failed logins. The other 3 of the 11 lines were successful logins. Five users appear in the log, but only four failed: `alice` only logged in successfully. The order is the order of each user's first failure: bob at 08:01, root at 09:14:45, admin at 09:14:48, carol at 11:02.

`root` and `admin`, all from `198.51.100.7`, are names every password-guessing tool tries first. That is the line a person would act on.

**Why a count beats a list.** Eleven lines can be read by eye. A server on the internet may log thousands in a night, and no one reads those. Counting by name turns a wall of text into a few lines that show a pattern: many attempts, few names, one address. It also throws something away. The summary no longer says *when* the attempts came, so keep the log for the follow-up questions.

`${1:-/var/log/office/auth.log}` made the argument optional without an `if`. With `set -u` it is also what stops the script complaining that `$1` is unset.

Measured: `log-summary /nope` stops at the `done < "$log"` line with `No such file or directory` and exit 1. The redirection failed before the loop ran.

```quiz
question: "Why does log-summary use ${failed[$user]:-0} instead of ${failed[$user]}?"
choices:
  - text: "The first time a user is seen there is no such key, and with set -u an unset element stops the script"
    correct: true
    why: ":-0 supplies 0 for a key that doesn't exist yet, so the first +1 gives 1."
  - text: "Because associative array values must be numbers"
    why: "Values are strings; arithmetic only reads them as numbers inside $(( ))."
  - text: "It makes the counts come out in order"
    why: "Order comes from the separate order array; :-0 only handles a missing key."
```

## Summary

- Bash rewrites the command line before it runs it. Parameter expansion, command substitution and arithmetic expansion are the three kinds this lab uses.
- The # forms trim the start of a value and the % forms trim the end. One sign removes the shortest match, and two remove the longest.
- The trimming forms never complain: if the pattern doesn't match, you get the value back unchanged.
- You cut the date out of each backup's name by describing its shape, so names with a space or another prefix worked too.
- You worked out each backup's age by subtracting seconds since 1970 and dividing by 86,400. Shell arithmetic is whole-number only, so the remainder is dropped.
- An indexed array keeps each item apart, spaces included. Quote it when you expand it, and test for an empty array before you use the last element.
- An associative array counts by name and must be declared first. Without the declaration, every counter lands in the same box, with no error.
- Associative arrays promise no order, so your log summary keeps a second, indexed array to print the users in first-seen order.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Parameter expansion | Replacing a variable's name with its value, perhaps trimmed or changed on the way | Concepts for this lab |
| Command substitution | Replacing a command with what it printed | Concepts for this lab |
| Arithmetic expansion | Replacing a whole-number calculation with its value | Concepts for this lab |
| Unix time | The number of seconds since 1 January 1970, UTC | Part 2 |
| Epoch | The moment Unix time counts from: the start of 1 January 1970 in UTC | Part 2 |
| Indexed array | A variable that holds a numbered list of strings, counted from 0 | Part 3 |
| Element | One item of an array | Part 3 |
| Associative array | A variable that maps keys to values, both strings | Part 4 |
| Key | The string that names one value in an associative array | Part 4 |

## Verify

```console
labctl check bash-scripts-expansions
```

The **Checks** panel runs the same checks.

## Security lens

- **The log is written by outsiders.** Whoever can make a program log something controls part of the line. A user name such as `x user=root` in a failed login lands in the line as text. `${line##*user=}` takes the *last* `user=`, so look at what a crafted name does to your parser before trusting the counts.
- **Arithmetic runs what it is given.** `$(( ))` evaluates its contents as an expression, and array subscripts inside it are evaluated too. Never put text an outsider controls inside `$(( ))` or `[[ -gt ]]` without checking first that it is only digits (`[[ $n =~ ^[0-9]+$ ]]`).
- **Spotting guessing.** Ten failed logins in a minute from one address is a password-guessing attack. Notice it on a real host with `journalctl -u ssh --since -1h | grep -c Failed`: the journal of the SSH service for the last hour, counting the lines that contain `Failed`. Module 32 covers blocking it.
- **Defaults can hide mistakes.** `${var:-default}` hides a variable that was meant to be set. Use it where a default is right, and `${var:?message}` (stop with a message if unset or empty) where it isn't.

## Further consideration

1. `log-summary` counts by user. How would you count by source address as well, in the same pass, and print the top address first? Which parts would need a second array, and which would `sort -k2 -n` do for you?
2. `backup-age` trusts the date in the name, not the file's own modification time (`stat -c %Y`). When would they differ, and which one should a backup check believe?

## Reference

- [GNU Bash manual, Shell Parameter Expansion](https://www.gnu.org/software/bash/manual/bash.html#Shell-Parameter-Expansion): `${p#…}`, `${p##…}`, `${p%…}`, `${p%%…}`, `${p//…/…}`, `${#p}`, `${p:-…}`, `${p:?…}` (Concepts, Parts 1, 4)
- [GNU Bash manual, Command Substitution](https://www.gnu.org/software/bash/manual/bash.html#Command-Substitution): `$( )`, backquotes, trailing newlines removed (Concepts, Part 2)
- [GNU Bash manual, Arithmetic Expansion](https://www.gnu.org/software/bash/manual/bash.html#Arithmetic-Expansion) and [Shell Arithmetic](https://www.gnu.org/software/bash/manual/bash.html#Shell-Arithmetic): whole-number operators, `/`, `%`, `**`, variables without `$` (Part 2)
- [GNU Bash manual, Filename Expansion](https://www.gnu.org/software/bash/manual/bash.html#Filename-Expansion): an unmatched glob stays as written, or disappears with `nullglob` (Part 3)
- [GNU Bash manual, Arrays](https://www.gnu.org/software/bash/manual/bash.html#Arrays): indexed and associative arrays, `declare -A`, `"${a[@]}"`, `${#a[@]}`, negative indices, `${!a[@]}` (Parts 3, 4)
- [GNU Coreutils manual, date invocation](https://www.gnu.org/software/coreutils/manual/html_node/date-invocation.html): `-d` and `+%s`, seconds since 1970-01-01 00:00 UTC (Part 2)
- [time(7)](https://man7.org/linux/man-pages/man7/time.7.html): the Unix time, counted from the Epoch (Part 2)
- [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737.html): 198.51.100.0/24 (TEST-NET-2), set aside for documentation (Scenario)
- [POSIX.1-2024 Rationale, Shell Command Language](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html): the two forms of command substitution (C.2.6.3), arithmetic with C's rules and the shell as a macro language (C.2.6.4) (Introduction, Concepts, Part 2)
- [S. R. Bourne, "UNIX Time-Sharing System: The UNIX Shell"](https://archive.org/details/bstj57-6-1971): string processing left to other programs (Concepts)
- [David G. Korn, "ksh: An Extensible High Level Language"](https://www.usenix.org/publications/library/proceedings/vhll/full_papers/korn.ksh.a): fewer processes, expr, the origin of arrays, associative arrays in ksh-93 (Introduction, Concepts)
- [Chet Ramey, "The Bourne-Again Shell"](https://aosabook.org/en/v1/bash.html): array elements can't be arrays (Part 3)
- [Google Shell Style Guide](https://google.github.io/styleguide/shellguide.html): arrays for lists of arguments (Part 3)
- [POSIX.1-2024 Base Definitions, 4.19 Seconds Since the Epoch](https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap04.html#tag_04_19): every day counted as exactly 86,400 seconds (Part 2)
- [Bash NEWS](https://tiswww.case.edu/php/chet/bash/NEWS): associative arrays among the new features of bash-4.0; [GNU download listing of bash-4.0.tar.gz](https://ftp.gnu.org/gnu/bash/), dated 2009-02-20 (Introduction, Part 4)
