# Arguments, options and loops: $@, getopts and while read

## Introduction

**What this lab is about, and the problem it solves.** A script with its values written inside it does one job on one file. To be reused, it has to take what it is given: the words typed after its name, options that change how it works, the files a glob finds and the lines of a file. Each kind of input has its own trap, where a space or a leading dash in the input quietly changes what the script does.

**The story so far.** The primer `bash-primer` tells how Stephen Bourne's shell made a file of commands into a program, and `bash-scripts-conditions` how that program decides, on exit statuses.

**Where getopts comes from.** `getopts` is the builtin this lab uses to read a script's options. C programs already had a shared routine for reading options, called getopt, which appears in the source of UNIX System III, an early 1980s release ([System III getopt.c](https://www.tuhs.org/cgi-bin/utree.pl?file=SysIII/usr/src/lib/libc/pdp11/gen/getopt.c)). The first attempt to give scripts the same help was a separate program, also called getopt. The FreeBSD manual lists among its bugs that arguments with white space or shell metacharacters generally fail ([FreeBSD getopt(1)](https://man.freebsd.org/cgi/man.cgi?query=getopt&sektion=1)).

The builtin with the extra s first appears in the Bourne shell of Unix System V Release 3, which Mascheck dates to 1986 ([Mascheck, The Traditional Bourne Shell Family](https://www.in-ulm.de/~mascheck/bourne/)).

**Where this lab fits.** This is lab 2 of a series of five: conditions (lab 1), arguments and loops (lab 2), functions and errors (lab 3), expansions and arrays (lab 4) and automation (lab 5). The text refers to them by these numbers. It follows `bash-scripts-conditions`; the next lab is `bash-scripts-functions-errors`.

## Before you start

- `bash-scripts-conditions`: `[[ ]]`, `case`, `&&` and `||`, exit statuses.
- `shell-files-expansion`: globs, quoting and word splitting.
- `shell-text-streams`: `<` and pipes.

## Scenario

`backup-check` from the last lab answers for one file at a time. `backup-check a.tar.gz b.tar.gz` silently ignores the second file. The office wants three things:

- one command that checks every backup in `/srv/backup`;
- a `-v` option to see what it is doing;
- a short report of who can log in to `srv1`.

In this lab the scripts learn to take what they are given: arguments, options, the files a glob finds and the lines of a file.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

The lab starts with lab 1's scripts in place: `/usr/local/bin/backup-check` (one file, `OK`, `EMPTY`, `MISSING`, `NOT A BACKUP`) and the fixed `disk-alert`. Open a terminal on `srv1`; you are `root`.

**What's real here.** Both nodes are containers: small Linux systems that share one virtual machine. Nothing about bash is simulated: every command, message and exit status here is what Debian 13's bash gives on any server. A setup script prepared a few things when the lab started:

| Stand-in | In this lab | On a real server |
|---|---|---|
| the backups in `/srv/backup` | small archives named after recent days, one empty file for a failed run, one name with a space, and a stray `notes.txt`; your dates depend on the day you started, so they differ from the ones printed here | written by a nightly backup job |
| the accounts `alice`, `bob` and `carol` | created by the setup script, so `/etc/passwd` has some people in it | real staff accounts |
| `/root/sample-passwd` | a small made-up file in the format of `/etc/passwd`, with four accounts, so you can check a report against an answer you know | — |
| `showargs` | a helper that prints the arguments it was given; it does no work | — |

## Concepts for this lab

The primer (`bash-primer`) explains word splitting in depth. This section gives the short version of what this lab's tasks use.

### Positional parameters

When a script starts, bash puts the words after its name into numbered variables, called the **positional parameters**: "positional" because each is named by its place on the command line.

| Name | Holds | For `bash /tmp/s.sh one "two words" three` |
|---|---|---|
| `$0` | the script's name as it was called | `/tmp/s.sh` |
| `$1`, `$2`, … | the arguments, one each | `$1=one`, `$2=two words` |
| `${10}` | the tenth and later need braces: `$10` is `$1` followed by a `0` | |
| `$#` | how many arguments there are | `3` |
| `"$@"` | all of them, each still its own word | `one` `two words` `three` |
| `"$*"` | all of them joined into one word, with a space between | `one two words three` |

`shift` throws `$1` away and moves the rest down: after one `shift`, measured, `$1` is `two words` and `$#` is 2. A function gets its own positional parameters while it runs (lab 3).

**Why numbers and not names.** A script can't know in advance what it will be called with: one file, or forty. Numbered slots work for any count, and the caller needs to know nothing about the names used inside. The cost falls on whoever reads the script later. The third argument says nothing about what it *is*, which is why careful scripts copy each one into a well-named variable in the first few lines.

### Options

An **option** changes how a command works, like `-l` in `ls -l`. The other arguments, the things the command works on, are its **operands**. The Portable Operating System Interface (POSIX) standard has rules for how options are written, its "Utility Conventions":

| Rule | Example |
|---|---|
| an option is a single letter after a `-` | `-v` |
| an option may take a value, the next word | `-d DIR` |
| options come before the operands | `backup-check -v a.tar.gz` |
| options can be grouped | `-vd DIR` is `-v -d DIR` |
| `--` ends the options | `backup-check -- -v.tar.gz` checks a file called `-v.tar.gz` |

bash's builtin `getopts` reads options by exactly these rules.

**Why a standard for a dash and a letter?** Imagine every tool on the server inventing its own style. You would have to look up each one before typing anything. Shared rules mean that what you learned from one command works for the next, and that a script can build a command line without special cases.

The last rule in the table exists for a problem you will meet sooner or later: a file whose name begins with a dash looks just like an option, and only the double dash can say "no, this really is a file".

### Reading lines

`read` reads one line from its standard input (stdin): the keyboard, or a file or pipe connected to it. It splits the line into variables at the characters in `IFS`, the Internal Field Separator. By default those are space, tab and newline. In a `while read` loop, `read` fails at the end of the input, and that ends the loop.

**Why read has to be part of the shell.** Its whole purpose is to put values into *your* variables. An ordinary program runs as a separate process, and a separate process can't change its caller's variables. The POSIX standard makes the same point: read affects the current shell, so it must be built in, and run inside a subshell (a copy of the shell) it changes nothing for the caller ([POSIX read, Rationale](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/read.html)). Keep that second half in mind. It is the trap in Part 4.

## Part 1 — `"$@"`: passing arguments on unchanged

### The idea

A script often hands its own arguments to another command: `backup-check` will loop over them, and a wrapper (a script that mainly starts another program) passes them to that program. The arguments arrived as separate words, one of them `office copy.tar.gz` with a space inside. Pass them on the wrong way and that one file becomes two that don't exist.

### See it

`showargs` is a helper on `srv1` that prints how many arguments it got, each between `<` and `>`, so you can see exactly where each one starts and ends.

You don't need a script to have positional parameters. `set --` followed by words sets your own shell's `$1`, `$2` and so on, as if your shell had been started with those arguments. The block shows the helper, sets two parameters (the first has a space in it), prints how many there are, and passes them to `showargs` in two ways:

```bash on:srv1
cat /usr/local/bin/showargs
set -- "office copy.tar.gz" notes.txt
echo "$#"
showargs "$@"
showargs "$*"
```

```text
2
2 arguments:
  <office copy.tar.gz>
  <notes.txt>
1 arguments:
  <office copy.tar.gz notes.txt>
```

`"$@"` passed two arguments, exactly as they were set. `"$*"` passed one, with both joined together.

`"$@"` is special: inside double quotes it still expands to one word per parameter. The bash manual ("Special Parameters") spells it out:

| Form | Expands to | Use it for |
|---|---|---|
| `"$@"` | `"$1" "$2" …`: one word each | passing arguments on, looping over them |
| `"$*"` | `"$1 $2 …"`: one word, joined with the first character of `IFS` (a space by default) | a message, such as `"called with: $*"`; never for passing files on |

**Why the quoted @ is allowed to break the rule.** Everywhere else, double quotes mean "keep this as one word". Here they mean "keep each of these as one word". Without that exception there would be no simple way to hand on a list of arguments whose names contain spaces: one pair of quotes would glue them together, and no quotes would cut them apart. It is worth learning as a single unit, quotes included, because without the quotes its special behavior is gone.

```show
title: "Three ways to pass on two arguments"
text: "Step through what showargs receives from \"$@\", \"$*\" and an unquoted $*, with the same two parameters."
simplifies: "The parameters are drawn as a table; bash keeps them as a list in the shell's memory and builds each command's arguments from it."
scene:
  type: table
  from: "bash-scripts-input-loops, showargs on srv1 (README runs, Part 1)"
tables:
  "showargs receives":
    columns: [form, "how many ($#)", arg 1, arg 2, arg 3]
    rows: []
simulate:
  - caption: "The shell holds two parameters: $1 is office copy.tar.gz, with a space, and $2 is notes.txt. echo \"$#\" prints 2."
  - caption: "\"$@\" expands to one word per parameter, so the space stays inside the first name: 2 arguments."
    tables: {"showargs receives": {set: [["\"$@\"", "2", office copy.tar.gz, notes.txt, ""]]}}
    mark: {"showargs receives": {"\"$@\"": ok}}
  - caption: "\"$*\" joins them into one word with a space between: right for a message, wrong for a file list."
    tables: {"showargs receives": {set: [["\"$*\"", "1", office copy.tar.gz notes.txt, "", ""]]}}
    mark: {"showargs receives": {"\"$*\"": warn}}
  - caption: "Unquoted, $* is joined and then split again at every space: 3 arguments, and the first name falls apart. Unquoted $@ measured the same."
    tables: {"showargs receives": {set: [["$*", "3", office, copy.tar.gz, notes.txt]]}}
    mark: {"showargs receives": {"$*": bad}}
```

**Predict.** How many arguments will `showargs $*` (no quotes) receive from the same two parameters?

**Task 1.** Measure it. Your answer is the number on the first line of `showargs`'s output:

```bash on:srv1
set -- "office copy.tar.gz" notes.txt
showargs $*
```

Type your answer line yourself, your answer in place of `COUNT`: `echo COUNT > /root/answers/star-count`

### What happened

```text
3 arguments:
  <office>
  <copy.tar.gz>
  <notes.txt>
```

`showargs` got three arguments from two parameters. Without quotes, `$*` is expanded and then goes through word splitting like any unquoted variable, so `office copy.tar.gz` became `office` and `copy.tar.gz`. Unquoted `$@` does the same (measured: also 3).

Only `"$@"`, with the quotes, passes every argument on exactly as it came. That is why `for f in "$@"` is the loop to use, and why the next tasks use it.

**How this shows up in real life.** A wrapper script with the unquoted form can work for years, because most file names on a server have no spaces. Then somebody copies in a folder from a laptop, and the script complains about files nobody has heard of, each named after half of a real one. When error messages mention pieces of names, look for missing quotes first.

```quiz
question: "A wrapper script runs backup-check $@ (no quotes) and is called with one file, \"my backup.tar.gz\". What does backup-check get?"
choices:
  - text: "Two arguments, my and backup.tar.gz"
    correct: true
    why: "Unquoted $@ is split at the space like any unquoted expansion."
  - text: "One argument, my backup.tar.gz"
    why: "Only the quoted form, \"$@\", keeps each argument whole."
  - text: "One argument, the literal text $@"
    why: "$@ is expanded with or without quotes; the quotes only stop the splitting."
```

## Part 2 — `getopts`: options before the files

### The idea

`backup-check -v a.tar.gz` should mean "check `a.tar.gz` and tell me what you're doing". Hand-written option parsing (`if [[ $1 = -v ]]`) breaks as soon as there are two options, or they are grouped, or an option takes a value. `getopts` does it the standard way, one option per call.

**Why a builtin and not a separate program.** A program can only hand back text, the shell cuts that text at its spaces, and an option value with a space in it arrives broken. The POSIX authors chose the builtin over the older separate program, getopt, for exactly this: it handles option values that contain blanks ([POSIX getopts, Rationale](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/getopts.html)).

**What it doesn't do.** It reads single letters only. Long options with two dashes and a word, which many GNU tools accept, are not part of the standard rules above, so a script that wants them needs its own loop. For an administrator's tool with three or four switches, single letters are usually enough.

### How it works

`getopts` reads one option each time it is called, so it runs in a `while` loop: `while getopts optstring name; do … done`. Each turn of the loop handles one option, usually with a `case` on its letter. These are the pieces:

| Piece | What it is |
|---|---|
| optstring | the letters the script accepts; a letter followed by `:` takes a value. `vd:` means `-v` alone and `-d VALUE` |
| *name* | the variable each call puts the option's letter in, such as `opt` |
| `OPTARG` | the option's value, for a letter with `:` |
| `OPTIND` | the number of the next argument to look at; it starts at 1 |
| exit status | 0 while there are options; 1 at the first operand or at `--`, which ends the loop |
| `?` | what *name* is set to for a letter not in the optstring; `getopts` also prints a message |

After the loop, `shift $((OPTIND - 1))` removes the options and leaves only the files in `"$@"`. (`$(( ))` is arithmetic, taught in lab 4.) The source for all of this is the bash manual, "Bourne Shell Builtins".

```show
title: "getopts walks backup-check -v -d /srv/backup a.tar.gz"
text: "Step through each getopts call with the optstring vd: (the form lab 3's backup-check uses) and watch OPTIND."
simplifies: "Only this one command line is shown; getopts also handles grouped letters such as -vd /srv/backup, one letter per call."
scene:
  type: table
  from: "bash-scripts-input-loops srv1: set -- -v -d /srv/backup a.tar.gz; getopts vd: opt (bash 5.2.37)"
tables:
  "after each call":
    columns: [call, exit status, "letter (opt)", "value (OPTARG)", "next word (OPTIND)"]
    rows: [[before, "", "", "", "1"]]
simulate:
  - caption: "Call 1 reads $1, -v. v is in the optstring with no colon, so it takes no value: OPTARG stays unset, and OPTIND moves to 2."
    tables: {"after each call": {set: [["1", "0", v, unset, "2"]]}}
    mark: {"after each call": {"1": ok}}
  - caption: "Call 2 reads -d. d: has a colon, so the next argument, /srv/backup, is its value, and OPTIND jumps by two, to 4."
    tables: {"after each call": {set: [["2", "0", d, /srv/backup, "4"]]}}
    mark: {"after each call": {"2": ok}}
  - caption: "Call 3 finds a.tar.gz, which doesn't start with -. Options are over: getopts sets opt to ? and exits 1, and a while loop would end here."
    tables: {"after each call": {set: [["3", "1", "?", unset, "4"]]}}
    mark: {"after each call": {"3": warn}}
  - caption: "shift $((OPTIND - 1)) drops the first three words. $# is now 1, and \"$@\" is just a.tar.gz: the files to check."
    tables: {"after each call": {set: [["shift 3", "", "", "", "$@ = a.tar.gz"]]}}
    mark: {"after each call": {"shift 3": ok}}
```

**Predict.** With the script below, what will `backup-check -x` print, and with what exit status?

**Task 2.** Replace `backup-check` with this version, which takes `-v` and any number of files, then try it. Compared with lab 1's script, four things are new:

| New in the script | What it does |
|---|---|
| `while getopts v opt … done` and `shift` | reads `-v`, rejects any other option with exit status 2, then leaves only the files |
| `[[ $# -gt 0 ]] \|\| { …; exit 2; }` | the guard: no files at all is also "used wrongly" |
| `for f in "$@"; do … done` | runs the old checks once for each file |
| `status=0` … `status=1` … `exit $status` | remembers that any file had a problem, and reports it at the end |

The last two lines run it with an unknown option, then with `-v` on two files, one of them the name with a space:

```bash on:srv1
cat > /usr/local/bin/backup-check <<'EOF'
#!/bin/bash
# backup-check: say whether backup files look usable.
# usage: backup-check [-v] FILE...
verbose=no
while getopts v opt; do
  case $opt in
    v) verbose=yes ;;
    *) echo "usage: backup-check [-v] FILE..." >&2; exit 2 ;;
  esac
done
shift $((OPTIND - 1))
[[ $# -gt 0 ]] || { echo "usage: backup-check [-v] FILE..." >&2; exit 2; }

status=0
for f in "$@"; do
  [[ $verbose = yes ]] && echo "checking $f"
  case $f in
    *.tar.gz | *.tgz | *.tar.zst) ;;
    *) echo "NOT A BACKUP $f"; status=1; continue ;;
  esac
  if [[ ! -e $f ]]; then
    echo "MISSING $f"; status=1
  elif [[ ! -s $f ]]; then
    echo "EMPTY $f"; status=1
  else
    echo "OK $f"
  fi
done
exit $status
EOF
cd /srv/backup
backup-check -x; echo "exit $?"
backup-check -v office-2026-12-14.tar.gz "office-2026-12-06 copy.tar.gz"; echo "exit $?"
```

Use your own dates from `ls /srv/backup`.

### What happened

```text
/usr/local/bin/backup-check: illegal option -- x
usage: backup-check [-v] FILE...
exit 2
checking office-2026-12-14.tar.gz
OK office-2026-12-14.tar.gz
checking office-2026-12-06 copy.tar.gz
OK office-2026-12-06 copy.tar.gz
exit 0
```

With `-x`, `getopts` printed its own complaint (`illegal option -- x`), set `opt` to `?`, and the `*)` branch printed the usage line and exited 2.

**Why the message looks old-fashioned.** That wording is a historical format, and the standard lets shells use their own. It only insists that the message identify three things: the program, the letter, and the kind of error ([POSIX getopts, Rationale](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/getopts.html)). So don't write a script that searches for this exact text. Test the exit status instead.

With `-v`, each file got a `checking` line first, and both were OK, so the exit status was 0. The file with a space arrived whole because the loop is over `"$@"`.

The per-file `exit 1` of lab 1 became `status=1`, and for a wrong name also `continue` (skip to the next file). One bad file must not stop the others being checked. The script exits with `$status` at the end, so one problem anywhere still gives 1.

**The cost of carrying on.** Finishing the list is right for a check, because you want to know about *every* bad backup, not only the first. It would be wrong for a job where each step depends on the one before, such as "copy, then delete the original". Ask which kind of job you are writing before you choose between stopping and remembering.

Measured: `backup-check -- -v.tar.gz` says `MISSING -v.tar.gz`, because `--` ended the options.

```quiz
question: "The optstring is vd:. What does getopts do with backup-check -d -v a.tar.gz?"
choices:
  - text: "It takes -v as the value of -d, because d: always takes the next argument"
    correct: true
    why: "A letter with a colon uses the next word as OPTARG, whatever it looks like."
  - text: "It sees -d without a value, then -v"
    why: "getopts doesn't guess: after -d it consumes the next word as the value."
  - text: "It stops at -v"
    why: "Options end at the first word that doesn't start with -, or at --; -v starts with -."
```

## Part 3 — Looping over a glob safely

### The idea

With no files named, `backup-check` should check everything in `/srv/backup`. The tempting way is `for f in $(ls /srv/backup)`. But the output of `ls` is just text, and unquoted it is split at every space, so `office-2026-12-06 copy.tar.gz` becomes two names, just like the unquoted `$*`.

A glob is safer. bash expands `"$dir"/*.tar.gz` into one word per matching file, spaces and all, with no splitting afterwards (bash manual, "Filename Expansion"). The quotes around `$dir` protect the folder name; the `*` stays outside them so that it still works as a pattern.

### The catch: a glob that matches nothing

If no file matches, bash leaves the pattern as it is. So the loop runs once, with `f` set to the pattern's own text, such as `/tmp/x/*.tar.gz`. Measured on an empty folder:

```text
loop got: /tmp/tmp.bLBEPNXtRH/*.tar.gz
```

**Why bash does something so odd.** At the keyboard it is helpful. If you type a pattern that matches nothing, the command receives your pattern and complains about it by name, so you can see what went wrong. Bourne's 1978 paper already specifies it: when no file name matches, the pattern is passed on unchanged ([Bourne 1978](https://archive.org/details/bstj57-6-1971)).

In a script it is a nuisance, since nobody is there to read the complaint. The paper describes the behavior and gives no reason, so the reason here is this lesson's own.

The shell option `nullglob` changes that: a pattern that matches nothing expands to nothing, and the loop runs zero times. That is also a trap. A backup check that finds nothing and says nothing has hidden the worst problem of all: there are no backups.

So the script does four things in order:

1. `shopt -s nullglob` turns the option on (`-s` for set).
2. `set -- "$dir"/*.tar.gz …` collects the matching files into the positional parameters, so `"$@"` now holds them.
3. `shopt -u nullglob` turns it off again (`-u` for unset), so the rest of the script behaves normally.
4. If `$#` is 0, it reports `NO BACKUPS` and exits 1.

**Why switch it off again.** With the option left on, *every* unmatched pattern in the rest of the script vanishes. A listing command whose pattern matched nothing would be left with no argument at all, and would cheerfully list the current folder. Turning the option on for one line and off again keeps the surprise away from code you write next year.

```show
title: "One glob, two folders"
text: "Step through \"$dir\"/*.tar.gz in /srv/backup and in an empty folder, with and without nullglob."
simplifies: "Only *.tar.gz is drawn; the script also adds *.tgz and *.tar.zst in the same way."
stage:
  nodes:
    pat: {at: [40, 130], icon: "✳", label: "\"$dir\"/*.tar.gz"}
    full: {at: [280, 40], icon: "📁", label: "/srv/backup"}
    empty: {at: [280, 220], icon: "📂", label: "an empty folder"}
    loop: {at: [520, 130], icon: "🔁", label: "for f in …"}
  links:
    - pat-full
    - pat-empty
    - full-loop
    - empty-loop
tables:
  "the loop gets":
    columns: [folder, nullglob, words]
    rows: []
simulate:
  - caption: "In /srv/backup the pattern matches four names, in sorted order. Each is one word, the one with a space included: nothing splits them."
    send: [{from: pat, to: full, label: "match", color: "#1c7ed6"}, {from: full, to: loop, label: "4 names", color: "#2b8a3e", at: 0.7}]
    tables: {"the loop gets": {set: [["/srv/backup", "either", "4 files"]]}}
  - caption: "In an empty folder nothing matches, and by default bash keeps the pattern itself. The loop runs once on a file called *.tar.gz."
    send: [{from: pat, to: empty, label: "no match", color: "#1c7ed6"}, {from: empty, to: loop, label: "the pattern", color: "#c92a2a", at: 0.7}]
    tables: {"the loop gets": {set: [["empty", "off", "1: the pattern itself"]]}}
  - caption: "With nullglob on, the pattern turns into nothing and $# is 0. The script must notice that and report NO BACKUPS, or it ends with exit 0 having checked nothing."
    send: [{from: empty, to: loop, label: "nothing", color: "#e8590c"}]
    tables: {"the loop gets": {set: [["empty ", "on", "0 words"]]}}
    ports: {loop:empty: {text: "$# = 0", tone: warn}}
```

**Predict.** After this change, what exit status does `backup-check` with no arguments give on `srv1`, and why?

**Task 3.** Add a `-d DIR` option (default `/srv/backup`) and, when no files are given, check every backup in it. In the optstring `vd:`, the colon after `d` says `-d` takes a value, which arrives in `$OPTARG`. The last line tests an empty folder: `mktemp -d` creates a new, empty temporary folder and prints its name, and `"$(…)"` puts that name on the command line:

```bash on:srv1
cat > /usr/local/bin/backup-check <<'EOF'
#!/bin/bash
# backup-check: say whether backup files look usable.
# usage: backup-check [-v] [-d DIR] [FILE...]   (no FILE: every backup in DIR)
verbose=no
dir=/srv/backup
while getopts vd: opt; do
  case $opt in
    v) verbose=yes ;;
    d) dir=$OPTARG ;;
    *) echo "usage: backup-check [-v] [-d DIR] [FILE...]" >&2; exit 2 ;;
  esac
done
shift $((OPTIND - 1))

if [[ $# -eq 0 ]]; then
  shopt -s nullglob
  set -- "$dir"/*.tar.gz "$dir"/*.tgz "$dir"/*.tar.zst
  shopt -u nullglob
  [[ $# -gt 0 ]] || { echo "NO BACKUPS in $dir"; exit 1; }
fi

status=0
for f in "$@"; do
  [[ $verbose = yes ]] && echo "checking $f"
  case $f in
    *.tar.gz | *.tgz | *.tar.zst) ;;
    *) echo "NOT A BACKUP $f"; status=1; continue ;;
  esac
  if [[ ! -e $f ]]; then
    echo "MISSING $f"; status=1
  elif [[ ! -s $f ]]; then
    echo "EMPTY $f"; status=1
  else
    echo "OK $f"
  fi
done
exit $status
EOF
backup-check; echo "exit $?"
backup-check -d "$(mktemp -d)"; echo "exit $?"
```

### What happened

```text
OK /srv/backup/office-2026-12-06 copy.tar.gz
OK /srv/backup/office-2026-12-12.tar.gz
EMPTY /srv/backup/office-2026-12-13.tar.gz
OK /srv/backup/office-2026-12-14.tar.gz
exit 1
NO BACKUPS in /tmp/tmp.bLBEPNXtRH
exit 1
```

With no arguments, the script checked the four backup names in sorted order: three `OK` and one `EMPTY`. The exit status is 1 because last week's empty backup is still there. The check now finds it every time it runs, which is the point. `notes.txt` was never looked at, because the patterns only match backup names.

The empty folder from `mktemp -d` matched nothing, and the script said `NO BACKUPS` instead of checking a file called `*.tar.gz`. Your folder's name will differ from `/tmp/tmp.bLBEPNXtRH`: `mktemp` picks a random one. `set --` replaced the positional parameters, so the same loop serves both cases.

```quiz
question: "Why is for f in \"$dir\"/*.tar.gz safe for names with spaces, but for f in $(ls \"$dir\") is not?"
choices:
  - text: "A glob's results are not word-split; the output of $(ls) is, at every space"
    correct: true
    why: "Filename expansion happens after word splitting, so each matched name stays one word."
  - text: "ls puts quotes around names with spaces"
    why: "ls only shows quotes on a terminal; through $( ) the name arrives as plain text and is split."
  - text: "They are the same; both break"
    why: "Measured: the glob loop printed office-2026-12-06 copy.tar.gz as one name."
```

## Part 4 — `while read -r`: one line at a time

### The idea

The office wants a list of the accounts people log in with. `/etc/passwd` has one account per line, with seven fields separated by `:` (passwd(5)). Two of them are numbers: the user identifier (UID), the number Linux knows the account by, and the group identifier (GID) of its main group. Here is the line `ada:x:1001:1001:Ada:/home/ada:/bin/bash` from `/root/sample-passwd`, field by field:

| Field | 1 name | 2 password | 3 UID | 4 GID | 5 comment | 6 home | 7 shell |
|---|---|---|---|---|---|---|---|
| Value | `ada` | `x` (a placeholder) | `1001` | `1001` | `Ada` | `/home/ada` | `/bin/bash` |

On Debian, a person's account has a UID of 1000 or more. Service accounts have lower numbers, and many have the shell `nologin`, which refuses every login. So the report wants a UID of 1000 or more **and** a shell other than `nologin`.

**Why the password field holds only an x.** Many programs need this file, if only to turn a user number into a name, so every user on the system can read it. Encrypted passwords once sat here in plain view.

The manual page explains why that was tolerated: the hardware was too slow to crack a well-chosen password, and users were assumed to be friendly. Neither holds today, so the encrypted password now lives in /etc/shadow, which only the superuser can read, and the x marks where it used to be ([passwd(5)](https://man7.org/linux/man-pages/man5/passwd.5.html)).

### How it works

`while IFS=: read -r name _ uid _ _ home shell; do … done < /etc/passwd` reads one line per turn of the loop:

| Piece | What it does |
|---|---|
| `IFS=:` | written just before `read`, it applies to that `read` only: split this line at colons |
| `name _ uid _ _ home shell` | each field goes into the next variable; `_` is a throwaway name for fields the report doesn't use; the last variable gets the rest of the line |
| `-r` | keeps backslashes as they are: measured, `read` turns the line `a\b` into `ab`, and `read -r` keeps `a\b` |
| `< /etc/passwd` after `done` | feeds the file to the whole loop, one line per `read` |

**Why the separator is set on the same line.** `IFS` controls how the shell cuts up *every* unquoted value, not only what read sees. Change it for the whole script and a line far below starts splitting at colons instead of spaces. Written in front of a single command, the change lasts for that command only. POSIX notes that all the useful jobs for `IFS` are these two: splitting input for read, and splitting the results of expansions ([POSIX Rationale, C.2.6](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)).

### The trap: a pipe runs the loop in a subshell

The natural way to read a command's output is a pipe, `getent passwd | while read …`. (`getent passwd` prints the same kind of lines as `/etc/passwd`.) But each part of a pipeline runs in its own **subshell**: a copy of the shell, started just for that part (bash manual, "Pipelines"). So the loop counts in its copy, and the copy disappears when the loop ends, taking the count with it.

**Why a pipe needs copies at all.** The two sides of a pipe run at the same time, one writing while the other reads. One shell can't be in two places at once, so bash starts a process for each side. The POSIX authors knew that shells differ over the last part, and advised programmers to assume that a pipeline runs in a subshell, but not to depend on it ([POSIX Rationale, C.2.13](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)). This is why the same loop can count correctly in one shell and print 0 in another.

Measured on `srv1`, counting 32 accounts both ways:

```text
pipe: 0
process substitution: 32
```

The first line came from the pipe: the count was lost. The second came from `done < <(getent passwd)`. `<(…)` is **process substitution**: bash runs the command and gives the loop its output as a file name, so `<` can read from it like a file, and the loop itself runs in your shell. (`count=$((count + 1))` adds one; lab 4 teaches arithmetic.)

<details class="deeper"><summary>Going deeper: what process substitution gives you besides the count</summary>

There are two other ways to feed a command's output to a loop, and each has a cost. You could store the output in a variable first, but then the shell waits until the command has finished, and holds all of its output in memory. You could write it to a temporary file, but then you must name that file and clean it up.

Process substitution avoids both. Bash runs the command in the background and connects it to a pipe, which it presents as a file name, so the loop can start on the first line before the last one exists. Chet Ramey describes it as making up for command substitution's need to wait ([Ramey, "The Bourne-Again Shell"](https://aosabook.org/en/v1/bash.html)).

The price is that the command's exit status is easy to lose: the loop doesn't report it. If the command failing would matter, check for that separately.

</details>

Inside a script there is a second way out: `shopt -s lastpipe` runs the last part of a pipeline in the shell itself. It only works when job control (an interactive shell's handling of foreground and background jobs) is off, as it is in scripts. Measured, that also counted every account.

```show
title: "Why the counter stays 0 after a pipe"
text: "Step through count=0; getent passwd | while read … count=$((count + 1)) …; echo $count, then the same loop fed by < <(getent passwd)."
simplifies: "The tree is ps --forest run from inside the loop; getent's side of the pipe had already finished. The run's shell was bash -s, a script shell; yours is your terminal's bash."
scene:
  type: tree
  from: "bash-scripts-input-loops srv1: ps --forest inside the loop, getent passwd (bash 5.2.37)"
  nodes:
    - {id: sh, label: "your shell, PID 264"}
    - {id: sub, parent: sh, label: "subshell: bash, PID 298", hidden: true}
    - {id: ps, parent: sub, label: "ps --forest, PID 299", hidden: true}
start: {mark: {sh: {text: count=0, tone: info}}}
simulate:
  - caption: "bash starts both sides of the pipe. The loop runs in PID 298, a subshell: a copy of your shell, with its own copy of count."
    add: [sub, ps]
    mark: {sub: {text: "copy: count=0", tone: info}}
  - caption: "getent writes 32 lines into the pipe. The loop reads each one and adds 1, to its own copy."
    mark: {sub: {text: count=32, tone: warn}}
  - caption: "The input ends, the loop ends, and PID 298 exits. Its count dies with it: echo $count in your shell prints 0."
    del: [sub, ps]
    mark: {sh: {text: "count=0", tone: bad}}
  - caption: "With done < <(getent passwd), the loop's $BASHPID is 264: it runs in your shell, so the count survives. It prints 32."
    mark: {sh: {text: "count=32", tone: ok}}
```

**Predict.** `/root/sample-passwd` has four accounts. Which will `user-report -f /root/sample-passwd` list, and what count will it print?

**Task 4.** Write `/usr/local/bin/user-report`, which reads `/etc/passwd` (or the file given with `-f`) and counts as it goes. Inside the loop, the guard line `[[ $uid -ge 1000 && $shell != */nologin ]] || continue` skips every line that fails either test; `*/nologin` is a pattern, so it matches any path ending in `/nologin`. The block then runs the report on the real file and on the sample:

```bash on:srv1
cat > /usr/local/bin/user-report <<'EOF'
#!/bin/bash
# user-report: list the accounts people log in with (UID 1000 and up, not nologin), and count them.
# usage: user-report [-f FILE]   (default /etc/passwd)
file=/etc/passwd
while getopts f: opt; do
  case $opt in
    f) file=$OPTARG ;;
    *) echo "usage: user-report [-f FILE]" >&2; exit 2 ;;
  esac
done

count=0
while IFS=: read -r name _ uid _ _ home shell; do
  [[ $uid -ge 1000 && $shell != */nologin ]] || continue
  echo "$name $home $shell"
  count=$((count + 1))
done < "$file"
echo "$count login accounts"
EOF
chmod 755 /usr/local/bin/user-report
user-report
user-report -f /root/sample-passwd
```

### What happened

```text
alice /home/alice /bin/bash
bob /home/bob /bin/bash
carol /home/carol /bin/bash
3 login accounts
ada /home/ada /bin/bash
lin /home/lin /bin/sh
2 login accounts
```

On `srv1`, the three people's accounts made by the setup script passed both tests. In the sample, `ada` and `lin` passed. Every other account failed the guard:

| Account | UID | Shell | Skipped because |
|---|---|---|---|
| `root` | 0 | `/bin/bash` | UID below 1000 |
| `svc` (sample) | 998 | `/usr/sbin/nologin` | UID below 1000 (and `nologin`) |
| `nobody` | 65534 | `nologin` | its `nologin` shell: the UID alone would pass |
| `backup-agent` and the other system accounts | below 1000 | various | UID below 1000 |

The count is right because `< "$file"` feeds the loop without a pipe, so `count` lives in the script's own shell.

One more trap, measured: a last line with no newline at the end is never seen by `while read`. `read` fails when it hits the end of the input before a newline, even though it filled the variables, so the loop ends before using them.

**Why it hides so well.** Most tools end every file with a newline, so your tests pass. The file that lacks one often comes from a hand edit, or from a program that joined its lines together. For a long time the POSIX standard didn't say what read should do with such a file. The 2024 edition does, because the popular shells turned out to behave the same way ([POSIX read, Rationale](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/read.html)).

The result is dependable, but it is still a loop that stops one line early. A report that is short by exactly one entry, always the last, is the symptom to remember.

```quiz
question: "grep -v nologin /etc/passwd | while read -r line; do n=$((n + 1)); done; echo $n prints nothing useful. What is the smallest fix that keeps grep?"
choices:
  - text: "Feed the loop with done < <(grep -v nologin /etc/passwd)"
    correct: true
    why: "Process substitution gives the loop grep's output without putting the loop in a subshell."
  - text: "Add export n before the loop"
    why: "export copies a variable to child processes; nothing ever copies a child's change back."
  - text: "Use read without -r"
    why: "-r only decides what happens to backslashes; the loop would still run in a subshell."
```

## Summary

- The quoted form of all the arguments, with the at sign, passes each one on unchanged. You measured that the unquoted star form turned two arguments into three.
- The getopts builtin reads single-letter options by the standard rules, one per call. Shifting afterwards leaves only the files.
- Your check now takes options and any number of files. It remembers a problem and carries on, so one bad file doesn't hide the others.
- Loop over a glob and not over the output of ls, because a glob gives one word per file, whatever the name holds.
- A glob that matches nothing stays as its own text. With nullglob on, it disappears, and then the script must say that it found nothing.
- A while loop with read handles one line at a time. Set the field separator on the same line as read, and use the option that keeps backslashes.
- A loop at the end of a pipe runs in a subshell, so its counter is lost. Feed the loop from a file or from process substitution instead.
- You wrote a report that lists and counts the login accounts, and tested it on a sample file with a known answer.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Positional parameters | The numbered variables that hold a script's arguments | Concepts for this lab |
| Option | An argument that changes how a command works, written as a dash and a letter | Concepts for this lab |
| Operand | An argument the command works on, such as a file name | Concepts for this lab |
| Double dash | The argument that ends the options, so that what follows is never read as one | Concepts for this lab |
| `IFS` | The Internal Field Separator: the characters at which bash splits text into fields or words | Concepts for this lab |
| Optstring | The letters getopts accepts; a colon after a letter means it takes a value | Part 2 |
| nullglob | A shell option that makes a pattern with no match expand to nothing | Part 3 |
| UID | The user identifier, the number Linux knows an account by | Part 4 |
| Subshell | A copy of the shell, started for one part of a pipeline | Part 4 |
| Process substitution | Running a command and presenting its output as a file name | Part 4 |

## Verify

```console
labctl check bash-scripts-input-loops
```

The **Checks** panel runs the same checks.

## Security lens

- File names are input an attacker can choose. A file called `-rf` or `x; rm …` in a folder your script loops over is harmless with `"$f"` and `--`, and dangerous with `$f` or `$(ls)`. Notice it: `find /srv -name '-*' -o -name '* *'` lists names that will test your quoting.
- `getopts` stops at the first operand, so `backup-check a.tar.gz -v` treats `-v` as a file. That is the POSIX rule; a script that must never treat an option as a file uses `--` when it calls other programs.
- A `while read` loop that runs as root on a file anyone can write takes its orders from that file. Keep input files owned by root (`ls -l`), or check each field before using it, as `user-report` checks the UID.
- A report that silently skips the last line, or counts in a subshell, misleads whoever reads it. Test with input you know the answer to, as Task 4's check does.

## Further consideration

1. `user-report` trusts `/etc/passwd`, but accounts can also come from a directory service. What does `getent passwd` read that `/etc/passwd` doesn't, and which should the report use?
2. `backup-check` with no files checks every backup, so the old empty one fails it forever. What rule would you want instead (only the newest? only the last seven days?), and how would you express it with the tools so far?

## Reference

- [GNU Bash manual, Positional Parameters](https://www.gnu.org/software/bash/manual/bash.html#Positional-Parameters) and [Special Parameters](https://www.gnu.org/software/bash/manual/bash.html#Special-Parameters): `$1`, `${10}`, `$#`, `"$@"` against `"$*"` and the first character of `IFS` (Concepts, Part 1)
- [GNU Bash manual, Bourne Shell Builtins](https://www.gnu.org/software/bash/manual/bash.html#Bourne-Shell-Builtins): `getopts`, `OPTARG`, `OPTIND`, `?` for an unknown option; `shift` (Part 2)
- [POSIX Utility Conventions](https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap12.html): single-letter options, grouping, options before operands, `--` (Concepts, Part 2)
- [GNU Bash manual, Filename Expansion](https://www.gnu.org/software/bash/manual/bash.html#Filename-Expansion) and [The Shopt Builtin](https://www.gnu.org/software/bash/manual/bash.html#The-Shopt-Builtin): an unmatched pattern left as it is, `nullglob`, `lastpipe` (Part 3, Part 4)
- [GNU Bash manual, Word Splitting](https://www.gnu.org/software/bash/manual/bash.html#Word-Splitting): `IFS` and unquoted expansions (Parts 1, 3)
- [GNU Bash manual, Bash Builtins: read](https://www.gnu.org/software/bash/manual/bash.html#index-read): `-r`, splitting by `IFS`, the last variable gets the rest, failure at end of input (Part 4)
- [GNU Bash manual, Pipelines](https://www.gnu.org/software/bash/manual/bash.html#Pipelines) and [Process Substitution](https://www.gnu.org/software/bash/manual/bash.html#Process-Substitution): each part of a pipeline in a subshell, `<(…)` (Part 4)
- [passwd(5)](https://man7.org/linux/man-pages/man5/passwd.5.html): the seven fields of `/etc/passwd` (Part 4)
- [Debian Policy Manual, 9.2.2 UID and GID classes](https://www.debian.org/doc/debian-policy/ch-opersys.html#uid-and-gid-classes): 1000 and up for user accounts, 65534 for `nobody` (Part 4)
- [nologin(8)](https://man7.org/linux/man-pages/man8/nologin.8.html): the shell that refuses a login, for accounts nobody logs in to (Part 4)
- [mktemp(1)](https://man7.org/linux/man-pages/man1/mktemp.1.html): `-d` for a new temporary folder (Part 3)
- [System III getopt.c](https://www.tuhs.org/cgi-bin/utree.pl?file=SysIII/usr/src/lib/libc/pdp11/gen/getopt.c): the C routine in the UNIX System III source (Introduction)
- [FreeBSD getopt(1)](https://man.freebsd.org/cgi/man.cgi?query=getopt&sektion=1): the program for scripts and its trouble with white space and metacharacters (Introduction)
- [Sven Mascheck, The Traditional Bourne Shell Family](https://www.in-ulm.de/~mascheck/bourne/): the SVR3 shell (1986) gains the getopts builtin (Introduction)
- [POSIX getopts, Rationale](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/getopts.html): chosen because it handles option values with blanks; what the error message must identify (Part 2)
- [POSIX read, Rationale](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/read.html): read must be built in and has no effect from a subshell; input with no final newline (Concepts, Part 4)
- [S. R. Bourne, "UNIX Time-Sharing System: The UNIX Shell"](https://archive.org/details/bstj57-6-1971): an unmatched pattern is passed on unchanged (Part 3)
- [POSIX.1-2024 Rationale, Shell Command Language](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html): uses of `IFS` (C.2.6), pipelines and subshells (C.2.13) (Part 4)
- [Chet Ramey, "The Bourne-Again Shell"](https://aosabook.org/en/v1/bash.html): what process substitution is for (Part 4)
