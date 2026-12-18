# Expansions and arrays: ${var#…}, $( ), $(( )) and declare -A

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

All three can sit inside double quotes, and should when the result may contain spaces: `"$(date +%F)"`. Without quotes the result is split at spaces into separate words (the primer, `bash-primer`, shows how). The older backquote form `` `date +%F` `` does the same as `$( )` but can't be nested without backslashes.

### Parameter expansion: trimming without a program

These forms read a variable and give back a changed copy. The variable itself is untouched.

The patterns are the same globs as for file names: `*` matches any run of characters, and `[. ]` matches one dot or one space. Bash compares the pattern with the start or the end of the value and cuts off what matches.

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

## Part 1 — Cutting a name apart with `#` and `%`

### The idea

The date of each backup is in its name: `office-2026-12-14.tar.gz`. One way to get it out is `echo "$name" | cut -d- -f2-4 | cut -d. -f1`, which starts two programs per file.

Parameter expansion does it inside bash, in two cuts. Remove what comes before the date, then remove what comes after it.

### How it works

Take `name=office-2026-12-14.tar.gz`:

1. **Cut the front.** `date=${name#*-}` removes the shortest start that matches `*-` ("anything, then a dash"). That is `office-`, which leaves `2026-12-14.tar.gz`. (With `##` it would remove up to the *last* `-`, leaving `14.tar.gz`.)
2. **Cut the back.** `date=${date%%[. ]*}` removes the longest end that matches `[. ]*`: a dot or a space, then anything. The longest such end starts at the first dot, so `.tar.gz` goes and `2026-12-14` is left. For `office-2026-12-06 copy.tar.gz` the first match starts at the space, so ` copy.tar.gz` goes too.

A first cut, `${path##*/}`, removes the folder when the script is given a full path. The card follows all three.

```show
title: "Trimming office-2026-12-14.tar.gz down to its date"
text: "Step through the three expansions backup-age applies to each path."
simplifies: "How bash searches for the shortest or longest match is left out; the card shows only the match it picks."
stage:
  nodes:
    path: {at: [40, 130], icon: "📄", label: "$path"}
    name: {at: [240, 40], icon: "✂", label: "${path##*/}"}
    rest: {at: [440, 40], icon: "✂", label: "${name#*-}"}
    date: {at: [440, 220], icon: "📅", label: "${date%%[. ]*}"}
  links:
    - path-name
    - name-rest
    - rest-date
tables:
  "the value so far":
    columns: [step, removed, left]
    rows: []
simulate:
  - caption: "## with */ removes the longest start ending in /: the whole folder, /srv/backup/."
    send: [{from: path, to: name, label: "/srv/backup/office-…", color: "#1c7ed6"}]
    tables: {"the value so far": {set: [["1 ##*/", "/srv/backup/", "office-2026-12-14.tar.gz"]]}}
  - caption: "# with *- removes the shortest start ending in -: just office-. Two # would have removed up to the last dash."
    send: [{from: name, to: rest, label: "office-2026-12-14…", color: "#1c7ed6"}]
    tables: {"the value so far": {set: [["2 #*-", "office-", "2026-12-14.tar.gz"]]}}
  - caption: "%% with [. ]* removes the longest end that starts with a dot or a space: .tar.gz. What is left is the date, 2026-12-14, and no program was started to get it."
    send: [{from: rest, to: date, label: "2026-12-14.tar.gz", color: "#2b8a3e"}]
    tables: {"the value so far": {set: [["3 %%[. ]*", ".tar.gz", "2026-12-14"]]}}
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

### How it works

**Getting the number.** `date -d 2026-12-14 +%s` means "describe the date 2026-12-14 (`-d`), in the format `%s`, seconds since 1970". Without `-d`, `date +%s` gives the seconds for now.

`$(date +%s)` runs `date` in a subshell (a copy of the shell started for the job). It puts what `date` printed in place of the `$( )`, minus the trailing newline (bash manual, "Command Substitution"). Measured: `date -d 2026-12-14 +%s` printed `1797206400`, midnight of that day in UTC, the container's time zone.

**Doing the sum.** `$(( … ))` evaluates whole-number arithmetic: `+ - * / %` and `**` for powers. Variables are named without `$` (bash manual, "Shell Arithmetic"). Measured: `$(( 7 / 2 ))` is `3`, `$(( 7 % 2 ))` is `1`, `$(( 2**10 ))` is `1024`.

Division throws the remainder away. That is what you want for "whole days old": 1 day and 17 hours is 1.

```mermaid
flowchart TD
  A["$(date +%s): now in seconds"] --> C["$(( (today - day) / 86400 ))"]
  B["$(date -d 2026-12-14 +%s): that midnight"] --> C
  C --> D["whole days: the remainder is dropped"]
```

A day has 24 × 60 × 60 = 86400 seconds, which is the number the script divides by.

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

Inside `$(( ))`, `today` needs no `$`. `$(date …)` still does, because it is a command substitution, and bash expands it first.

A name with no date in it, such as `notes.tar.gz`, makes `date -d` fail (`date: invalid date ‘notes’`). The empty answer leaves `(today - ) / 86400`, bash stops with `syntax error: operand expected`, and nothing is printed for that name (measured with bash 5.2 on srv1). `set -e` is not what stops it: the exit status was even 0, so a script that calls `backup-age` can't tell it failed. A check such as `[[ $date =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || continue` before the arithmetic would skip such names.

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
text: "Step through files=(/srv/backup/*.tar.gz) and the three ways the script reads it."
simplifies: "The four elements are the backups measured when the lab was written; an array can hold any number."
stage:
  nodes:
    glob: {at: [40, 130], icon: "✳", label: "/srv/backup/*.tar.gz"}
    arr: {at: [280, 130], icon: "🗂", label: "files"}
    loop: {at: [520, 40], icon: "🔁", label: "for path in …"}
    last: {at: [520, 220], icon: "📝", label: "summary line"}
  links:
    - glob-arr
    - arr-loop
    - arr-last
tables:
  "files":
    columns: [index, element]
    rows: []
simulate:
  - caption: "The glob expands to four names in sorted order, and ( ) stores each one as an element, numbered from 0. The name with a space stays one element."
    send: [{from: glob, to: arr, label: "4 names", color: "#1c7ed6"}]
    tables: {"files": {set: [["0", "…/office-2026-12-06 copy.tar.gz"], ["1", "…/office-2026-12-12.tar.gz"], ["2", "…/office-2026-12-13.tar.gz"], ["3", "…/office-2026-12-14.tar.gz"]]}}
  - caption: "\"${files[@]}\" hands the loop four words, one per element, exactly as \"$@\" does for arguments."
    send: [{from: arr, to: loop, label: "\"${files[@]}\": 4 words", color: "#2b8a3e"}]
  - caption: "${#files[@]} is 4, and ${files[-1]} is the last element, index 3, the newest backup by name. The summary line is built from those two."
    send: [{from: arr, to: last, label: "4, …-14.tar.gz", color: "#2b8a3e"}]
    ports: {last:arr: {text: "newest: -14", tone: ok}}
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

The empty-array guard comes before the loop for a reason. With `set -u`, `${files[-1]}` on an empty array is an error (bash reports a bad array subscript). A check that crashes says less than one that says "no backups".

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

An **associative array** is a variable that maps strings, called keys, to strings, called values: `failed[bob]=2`. Picture a row of labelled jars instead of numbered boxes: each user gets a jar the first time they show up.

It must be declared with `declare -A`. Without that, bash treats `failed[bob]` as an indexed array, and reads the word `bob` as an arithmetic expression (an unset variable, so 0). Measured without it: `failed[bob]=2; failed[root]=3` left one element, `[0]="3"`. Both users landed in box 0, and root overwrote bob.

### How it works

Each log line looks like `2026-12-14T08:01:12 login failed user=bob from=192.168.1.20`. For each line the script:

1. skips it unless it contains ` login failed ` (a `[[ == ]]` pattern from lab 1);
2. cuts out the user with two expansions: `${line##*user=}` (everything after `user=`), then `${user%% *}` (up to the first space);
3. adds one: `failed[$user]=$(( ${failed[$user]:-0} + 1 ))`. `:-0` gives 0 for a user not seen yet, which `set -u` would otherwise stop on.

The keys come back with `"${!failed[@]}"`, but the manual gives them no order. Measured, keys added as `bob`, `root`, `eve` came back as `bob eve root`. So the script also keeps an indexed array, `order`, and appends a user to it only when that user is new.

```show
title: "Counting failed logins in an associative array"
text: "Step through the first five lines of auth.log going into failed[ ] and order."
simplifies: "Only the first five of the 11 lines are drawn; the other six follow the same rules."
stage:
  nodes:
    log: {at: [40, 130], icon: "📜", label: "auth.log"}
    filter: {at: [260, 130], icon: "🔍", label: "login failed?"}
    counts: {at: [480, 40], icon: "🗂", label: "failed[ ]"}
    order: {at: [480, 220], icon: "📋", label: "order"}
  links:
    - log-filter
    - filter-counts
    - filter-order
tables:
  "failed":
    columns: [key, value]
    rows: []
  "order":
    columns: [index, user]
    rows: []
simulate:
  - caption: "Line 1 is login ok user=alice. The [[ == ]] pattern doesn't match, so continue skips it: alice gets no counter."
    send: [{from: log, to: filter, label: "login ok alice", color: "#1c7ed6", drop: "not a failure"}]
  - caption: "Line 2 is a failure for bob. ${failed[bob]:-0} is 0, bob is new, so he goes into order and his counter becomes 1."
    send: [{from: log, to: filter, label: "failed bob", color: "#1c7ed6"}, {from: filter, to: counts, label: "bob +1", color: "#2b8a3e", at: 0.7}, {from: filter, to: order, label: "bob is new", color: "#2b8a3e", at: 0.7}]
    tables: {"failed": {set: [[bob, "1"]]}, "order": {set: [["0", bob]]}}
  - caption: "Line 3 is bob again. His counter goes to 2; he is not new, so order doesn't change. Line 4 (login ok for bob) is skipped."
    send: [{from: log, to: filter, label: "failed bob", color: "#1c7ed6"}, {from: filter, to: counts, label: "bob +1", color: "#2b8a3e", at: 0.7}]
    tables: {"failed": {set: [[bob, "2"]]}}
  - caption: "Line 5 is root from 198.51.100.7, the outside address: a new key and a new entry in order. The other six lines go the same way. At the end, the loop over order prints each user's count in the order they first failed, then the total."
    send: [{from: log, to: filter, label: "failed root", color: "#c92a2a"}, {from: filter, to: counts, label: "root +1", color: "#2b8a3e", at: 0.7}, {from: filter, to: order, label: "root is new", color: "#2b8a3e", at: 0.7}]
    tables: {"failed": {set: [[root, "1"]]}, "order": {set: [["1", root]]}}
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
- [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737): 198.51.100.0/24 (TEST-NET-2), set aside for documentation (Scenario)
