# How bash expands a line: globs, braces and quotes

## Before you start

- `shell-files-tree`: absolute and relative paths, hidden files, `ls -l`.
- `shell-first-steps-commands`: `cp`, `mv`, `rm`, `mkdir`.
- shell-first-steps-files-and-pipes: the pipe symbol between commands and the redirect symbol that sends output into a file.

This is lab 2 of a series of four. "Lab 4" below is the lab on finding files, shell-files-find.

## Scenario

`tally`'s log is in its place and the impostor in the inbox has a name. Now the office has three jobs for you: copy its 2025 photos into an album, make a folder tree for three new projects, and tidy up a few awkward file names. Each job is one command, once you know what bash, the shell you type into, does to a line before the command ever runs.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

> **What's real here.** `srv1` is a container that shares the PYITE virtual machine's kernel, but this lab never touches the kernel's side of things: everything happens inside bash, which behaves here exactly as on any Debian server. The animated cards are drawings of what bash does inside itself; you see the real result in each command's output.

## Concepts for this lab

### The shell rewrites your line first

When you press Enter, bash doesn't hand your text to the program. It works like an editor who rewrites your note before passing it on:

1. It reads the line and splits it into **words**, mostly at spaces.
2. It rewrites those words. This rewriting is called **expansion**, because one short word can grow into many.
3. Only then does it start the program, with the rewritten words as its list of **arguments**.

The program never sees your `*`, your braces or your quotes; it sees what bash made of them. The primer (`shell-primer`, "How bash reads a line") follows one line through every step.

Why should the shell, and not each program, do this work? In this lesson's own reasoning: if the shell does it, every program gets patterns for free, and they behave the same everywhere: ls, cp and rm never need their own wildcard code. The cost is the one this lab keeps showing: the program can't tell what you meant, only what bash produced, so a pattern that goes wrong goes wrong silently.

The GNU Bash manual (§3.5, "Shell Expansions") fixes the order of the rewriting steps. This lab uses steps 1, 4 and 5, and how quotes switch them off; step 2 appears only in Part 4, and the series lab `shell-environment-variables` teaches variables properly:

| Order | Expansion | You write | Bash makes |
|---|---|---|---|
| 1 | brace expansion | `file{,.bak}` | `file file.bak` |
| 2 | tilde, variable, arithmetic and command substitution, left to right | `~alice`, `$HOME`, `$((2+3))`, `$(date +%A)` | `/home/alice`, `/root`, `5`, `Tuesday` |
| 3 | word splitting | the result of an unquoted `$var` | separate words at spaces, tabs and newlines |
| 4 | filename expansion (globbing) | `2025-*.jpg` | the matching file names, sorted |
| 5 | quote removal | `'a b'` | `a b`, one word, quotes gone |

In plain words, row by row:

1. **Braces** make several words from a list: `file{,.bak}` becomes `file` and `file.bak`.
2. **Tilde, variables and substitutions** replace a short form with its value: `~alice` is alice's home directory, `$HOME` holds yours, `$((2+3))` does arithmetic, and `$(date +%A)` runs `date` and puts its output in the line.
3. **Word splitting** cuts the results of step 2 into separate words at spaces, unless they were in double quotes.
4. **Globbing** replaces a pattern such as `2025-*.jpg` with the names of the files that match.
5. **Quote removal** takes away the quote characters, once they have done their job.

Two consequences run through this lab. First, because brace expansion comes before globbing, braces can make names that don't exist yet, while a glob only finds names that do. Second, quotes are instructions to bash, not part of the text: they decide which of these steps happen, and then they disappear.

Only three of the five steps can turn one word into several: brace expansion, word splitting and filename expansion. The others always turn one word into one word ([bash(1), EXPANSION](https://man7.org/linux/man-pages/man1/bash.1.html)). Those three are where surprises come from, because they change how many arguments a program receives, and so which argument means what.

<details class="deeper"><summary>Going deeper: why braces come first, and why splitting is limited</summary>

The Portable Operating System Interface (POSIX) standard, which bash aims to follow, allows brace expansion but doesn't require it. If a shell has it, it must run before all the standard expansions. The standard's authors considered a variant that ran it after word splitting, and rejected it: if a variable or a command's output happened to look like a brace expression, it would be expanded by surprise, and a script could no longer trust a variable holding an arbitrary path ([POSIX.1-2024 Rationale, C.2.6](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)).

Word splitting has a similar lesson. The splitting characters, set in the variable `IFS` (the internal field separator), are used only on the results of variables and substitutions. Earlier shells split every word with them, which had severe problems: the shell could no longer parse its own script, and there were important security implications ([POSIX.1-2024 Rationale, C.2.6](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)).

</details>

### Seeing what bash will run

Two safe ways to test a pattern before `cp`, `mv` or `rm` act on it:

- **`echo` in front.** `echo` just prints its arguments. So `echo rm *.log` shows exactly the words bash would give `rm`, and removes nothing.
- **`set -x`.** After it, bash prints every command after expansion, with a `+` in front, before running it. `set +x` turns that off.

Both work because they show you the arguments after every rewriting step, which is the only version the program ever gets. The plus sign in the trace is not fixed: it is the value of the variable PS4, whose default is a plus and a space, and bash repeats its first character to show deeper levels of nesting ([bash(1), Shell Variables](https://man7.org/linux/man-pages/man1/bash.1.html)). Of the two, echo is the safer habit before a destructive command, because nothing runs at all; set -x shows the words only as the command is already being run.

## Part 1 — Globs: patterns for names that exist

### The idea

`/srv/photos` holds 25 files from two years, in three formats, plus some backups. Typing the nine names you want is slow and error-prone. A **glob** is a pattern that bash matches against the names in a directory, the way a library catalog lets you ask for "every title starting with *Net*". (The name comes from `/etc/glob`, the early Unix program that once did this job; Background tells the story.)

### How it works

| Pattern | Matches | Example |
|---|---|---|
| `*` | any run of characters, including none | `2025-*` |
| `?` | exactly one character | `2025-0?-*` matches months 01–09 |
| `[...]` | one character from the set or range | `202[45]-*`, `[0-9]` |
| `[!...]` | one character not in the set | `[!.]*` |

Three rules surprise people:

- **The pattern must match the whole name.** So `*.jpg` doesn't match `2025-03-01.jpg.bak`: that name goes on past `.jpg`.
- **A leading dot must be typed.** `*` skips hidden files, as `ls` does.
- **If nothing matches, bash leaves the pattern as it is**, so the command gets a literal `*`. (The `nullglob` option changes that; it is off by default.)

The last rule is a compromise with a history. The original Unix definition expanded a pattern into its list of matches, and that list could be empty, which was not an error. POSIX later required a pattern that matches nothing to be left unchanged ([glob(7)](https://man7.org/linux/man-pages/man7/glob.7.html)). As this lesson reads the trade, the gain is that the command sees something and can complain about it; the cost is that a command which accepts any name, like echo or mkdir, quietly works on the pattern itself.

Bash lets you choose. With the nullglob option, a pattern that matches nothing is removed from the line. With the failglob option, it is an expansion error and the command is not run at all ([bash(1), Pathname Expansion](https://man7.org/linux/man-pages/man1/bash.1.html)). Two smaller rules complete the picture: a star or question mark never matches a slash, so a pattern matches within one directory level; and a range such as [a-z] follows the sorting order of the current locale (the system's set of language and cultural rules), not plain alphabet order ([glob(7)](https://man7.org/linux/man-pages/man7/glob.7.html)).

Try two patterns. `cd` moves you into the photos folder first, so the patterns can be short. `202[45]` matches `2024` or `2025`, and `-11-` picks November:

```bash on:srv1
cd /srv/photos
echo 202[45]-11-*.jpg
echo nomatch*.gif
```

```text
2024-11-02.jpg 2024-11-14.jpg 2024-11-28.jpg 2025-11-02.jpg 2025-11-14.jpg 2025-11-28.jpg
nomatch*.gif
```

The first pattern matched six November photos, three from each year, in sorted order. `2025-11-01.jpg.bak` and `2025-11-01.png` were left out because they don't end in `.jpg`. The second matched nothing, so `echo` received the pattern itself and printed it.

**Predict.** What will `echo /srv/photos/2025-*` print that `echo /srv/photos/2025-*.jpg` doesn't?

```show
title: "cp never sees the star"
text: "Step through bash turning one pattern into nine file names before cp starts."
simplifies: "Only the photos folder is drawn; bash reads it with the same system calls ls uses."
stage:
  nodes:
    you: {at: [40, 120], icon: "⌨", label: "your line"}
    bash: {at: [230, 120], kind: server, label: "bash"}
    photos: {at: [230, 250], icon: "📁", label: "/srv/photos"}
    cp: {at: [430, 120], icon: "⚙", label: "cp"}
  links:
    - you-bash
    - bash-photos
    - bash-cp
tables:
  "arguments cp gets":
    columns: [n, argument]
    rows: []
simulate:
  - caption: "You type cp /srv/photos/2025-*.jpg /srv/album/ and press Enter. bash splits it into three words."
    send: [{from: you, to: bash, label: "cp …2025-*.jpg …", color: "#1c7ed6"}]
  - caption: "The second word holds a *, so bash reads the directory and keeps every name that matches the whole pattern."
    send: [{from: photos, to: bash, label: "25 names", color: "#1c7ed6"}]
  - caption: "Nine names match, sorted. 2025-03-01.png and 2025-03-01.jpg.bak don't: the pattern must end in .jpg."
    tables: {"arguments cp gets": {set: [["1", /srv/photos/2025-03-02.jpg], ["2–8", "… 7 more, in sorted order …"], ["9", /srv/photos/2025-11-28.jpg], ["10", /srv/album/]]}}
  - caption: "bash starts cp with ten arguments. cp copies nine files into the last one, a directory, without ever seeing the pattern. /srv/album ends up with the nine 2025 JPEG photos, which is what Task 1 asks for."
    send: [{from: bash, to: cp, label: "10 arguments", color: "#2b8a3e"}]
```

**Task 1.** Copy exactly the 2025 photos in the Joint Photographic Experts Group (JPEG) format (names ending in `.jpg`) into `/srv/album`, using one glob. Check the pattern with `echo` first, then copy, then list the album. When `cp` gets several files, the last argument must be a directory to copy them into; the trailing `/` makes that clear:

```bash on:srv1
echo /srv/photos/2025-*.jpg
cp /srv/photos/2025-*.jpg /srv/album/
ls /srv/album
```

### What happened

The answer to the Predict: `2025-*` also matches `2025-summary.txt`, the three `.png` files and the three `.jpg.bak` backups. Adding `.jpg` at the end kept only names that finish there, so `echo` printed nine paths. That makes the 25 files add up: 9 JPEG photos from 2024, 9 from 2025, 3 `.png`, 3 `.jpg.bak` and 1 summary.

`cp` received nine source names and a target directory, and copied them one by one; `ls /srv/album` lists the nine. Had the pattern matched nothing, `cp` would have looked for a file literally called `2025-*.jpg` and said so (`No such file or directory`). That message is your clue that the pattern, not the files, is wrong.

Notice the order of events. bash read /srv/photos and built the list before cp existed; cp then copied names it was given, and never listed the folder. If a file had been added between those two moments, cp would not know.

bash looks at the disk only when a word holds an unquoted star, question mark or opening square bracket. The POSIX rationale explains why: otherwise a variable holding a printf format such as %s\n could be matched against the disk, and replaced by an oddly named file called %sn if one happened to exist, losing its backslash ([POSIX.1-2024 Rationale, C.2.14.3](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)).

<details class="deeper"><summary>Going deeper: when a glob is too big</summary>

All the names a glob produces must fit in the space the kernel allows for a new program's arguments and environment. POSIX lets a system advertise that limit as ARG_MAX. On Linux since 2.6.23, most architectures size it at a quarter of the stack size limit. Past it, starting the program fails with the error `E2BIG`, before the program runs at all ([execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html)). find's -exec ... + form (lab 4) sidesteps the limit: POSIX requires it to split the names into runs that each stay under ARG_MAX ([POSIX find](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html)).

</details>

```quiz
question: "/srv/photos has no .gif files. What does echo /srv/photos/*.gif print?"
choices:
  - text: "/srv/photos/*.gif, the pattern itself"
    correct: true
    why: "With nullglob off (the default), a pattern that matches nothing is left as it is."
  - text: "Nothing: an empty line"
    why: "That is what happens only with shopt -s nullglob."
  - text: "Every file in the folder"
    why: "The whole pattern must match, including .gif."
```

## Part 2 — Braces: names that don't exist yet

### The idea

Three projects each need `docs`, `src` and `tests` folders: nine directories. A glob can't help, because they don't exist to be matched. **Brace expansion** generates words from a list, whatever is or isn't on disk.

Bash's manual describes it as similar to filename expansion, except that the names generated need not exist, and stresses that it is "strictly textual": bash applies no meaning to the text around or between the braces ([bash(1), Brace Expansion](https://man7.org/linux/man-pages/man1/bash.1.html)). That is what it buys you and what it costs. It can't fail by finding nothing, but it can't check anything either: a typo inside the braces becomes a folder named after the typo.

### How it works

`{a,b,c}` becomes three words, each with whatever is written before and after the braces: `x{a,b,c}y` gives `xay xby xcy`. Then three more forms:

- **Two sets multiply:** `{alpha,beta}/{docs,src}` gives 2 × 2 = 4 words.
- **A range counts:** `{1..5}` is `1 2 3 4 5`.
- **An empty item is allowed**, which makes a handy backup idiom: `cp file{,.bak}` is `cp file file.bak`.

A few rules decide whether braces expand at all, and they explain the odd cases you will meet. Bash expands a brace pair only if it holds at least one unquoted comma or a valid range; anything else is left exactly as typed. The results keep their left-to-right order and are not sorted, unlike a glob's. And a dollar sign followed by a brace is never treated as brace expansion, so it can't collide with the shell's variable syntax ([bash(1), Brace Expansion](https://man7.org/linux/man-pages/man1/bash.1.html)).

<details class="deeper"><summary>Going deeper: brace expansion is not in every shell</summary>

The Bash list of frequently asked questions (FAQ) compares bash's braces with the C shell's (csh) and names the only difference: bash requires at least one unquoted comma, as the Korn shell (ksh) and zsh do too ([Bash FAQ, D2](https://tiswww.case.edu/php/chet/bash/FAQ)). The POSIX standard allows brace expansion but does not require it ([POSIX.1-2024 Rationale, C.2.6](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)). So a script written for the plain sh shell can't count on it. Ranges have more options in bash: a leading zero, as in a range from 01 to 10, pads every number to the same width, and a third number sets the step ([bash(1), Brace Expansion](https://man7.org/linux/man-pages/man1/bash.1.html)).

</details>

Try the first two. bash prints the words; nothing is made yet:

```bash on:srv1
echo /srv/projects/{alpha,beta}/{docs,src}
echo {1..5}
```

```text
/srv/projects/alpha/docs /srv/projects/alpha/src /srv/projects/beta/docs /srv/projects/beta/src
1 2 3 4 5
```

```show
title: "One word becomes nine"
text: "Step through brace expansion with echo in front, so bash prints the words it made and nothing is created."
simplifies: "The two runs from See it are shown; Task 2's line, three lists of three, works the same way and prints nine paths."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "shell-files-expansion, bash 5.2 on srv1 (Part 2, See it)"}
simulate:
  - caption: "Two brace lists of two choices each. bash writes every pair, keeping the text around the braces: 2 × 2 = 4 words, the first list changing slowest. It never looks at the disk."
    run:
      cmd: "echo /srv/projects/{alpha,beta}/{docs,src}"
      out: "/srv/projects/alpha/docs /srv/projects/alpha/src /srv/projects/beta/docs /srv/projects/beta/src"
      hl: {"/srv/projects/alpha/docs": info, "/srv/projects/beta/src": info}
  - caption: "A range counts for you: {1..5} becomes five words."
    run:
      cmd: "echo {1..5}"
      out: "1 2 3 4 5"
      hl: {"1 2 3 4 5": ok}
  - caption: "Task 2 has three projects and three folders: 3 × 3 = 9 words. mkdir -p gets nine paths and makes each one, so nothing had to exist first."
```

**Predict.** How many words does `echo {a,b}{1,2,3}` print, and in what order?

**Task 2.** Make the `docs`, `src` and `tests` folders for the projects `alpha`, `beta` and `gamma` under `/srv/projects`, in one command. Check the words with `echo` first; `mkdir -p` makes each directory and any missing parents; then `ls` lists what you made:

```bash on:srv1
echo /srv/projects/{alpha,beta,gamma}/{docs,src,tests}
mkdir -p /srv/projects/{alpha,beta,gamma}/{docs,src,tests}
ls /srv/projects/*
```

### What happened

The Predict's echo prints six words, a1 a2 a3 b1 b2 b3: two choices times three, with the first list changing slowest. In Task 2, the `echo` line printed nine paths: 3 projects × 3 folders. `mkdir -p` made each one, and `-p` also made `/srv/projects` and the three project folders on the way. Then `ls /srv/projects/*` used a glob on the result: the projects now exist, so a pattern can find them, and `ls` listed the three folders inside each.

Braces make words, globs find names, and that order (braces first) is why the two combine so well.

The same order has a practical edge. A brace word can contain glob characters, and they survive into the glob step: a word like a brace list of 2024 and 2025 followed by -*.jpg first becomes two patterns, then each pattern is matched against the disk. The other way round is impossible, because by the time globbing runs, brace expansion is over ([bash(1), Brace Expansion](https://man7.org/linux/man-pages/man1/bash.1.html)).

```quiz
question: "What does cp report.txt{,.bak} run?"
choices:
  - text: "cp report.txt report.txt.bak"
    correct: true
    why: "The empty first item gives report.txt, the second report.txt.bak."
  - text: "cp report.txt.bak"
    why: "The empty item still makes a word: report.txt."
  - text: "It copies every file ending in .bak"
    why: "Braces don't look at the disk; that would be a glob, *.bak."
```

## Part 3 — Names with spaces and brackets

### The idea

Bash splits a line into words at spaces. It also treats a few characters, called **metacharacters**, as part of its own grammar: `(`, `)`, `;`, `&`, `|`, `<` and `>`. You met two of them already: `|` makes a pipe and `>` sends output to a file.

A file called `meeting notes (draft).txt` contains spaces and brackets (here the round ones, also called parentheses). Typed as it is, bash sees three words and a bracket it doesn't expect, long before `mv` could look for any file.

The file itself is fine, as Task 3 shows: it is the shell's grammar, not the file system, that makes these characters awkward. The set of special characters is kept deliberately small. The POSIX rationale says that existing widespread use of some characters unquoted rules out giving them a special meaning: commas appear in file names, and the token made of an opening and a closing brace is passed unquoted to find and xargs ([POSIX.1-2024 Rationale, C.2.2](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)). Each character the shell claims is one more character every user has to quote.

### How it works

Quoting tells bash "this is all one word, and these characters are just text". Three ways do it:

| Quoting | Example | Effect |
|---|---|---|
| backslash | `meeting\ notes\ \(draft\).txt` | the next character only loses its special meaning |
| single quotes | `'meeting notes (draft).txt'` | everything inside is literal |
| double quotes | `"meeting notes (draft).txt"` | literal, except `$`, the backtick and `\` (Part 4) |

Tab completion writes the backslashes for you: type `mv /srv/inbox/mee` and press Tab.

Why three kinds instead of one? In this lesson's reading, each covers a gap in the others. A backslash is precise but tiring for long names. Single quotes are total, so not even a single quote can appear inside them, not even after a backslash ([bash(1), QUOTING](https://man7.org/linux/man-pages/man1/bash.1.html)). Double quotes keep spaces together but still let variables and command output in. The POSIX rationale points out that one word may be built from pieces quoted in all three ways, side by side, which permits any combination of characters ([POSIX.1-2024 Rationale, C.2.2.2](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)).

**Predict.** What will bash say if you run `mv meeting notes (draft).txt meeting-notes.txt` in `/srv/inbox` without quotes?

```show
title: "Where bash cuts the line"
text: "Step through how bash cuts the name into words, unquoted and quoted, then the mv line both ways."
simplifies: "The unquoted mv was run through bash -c, so its message starts bash: -c: line 1; typed at the CLI prompt (an interactive shell that is not a login shell) it starts bash: and has no -c: line 1. Only a login shell starts it -bash. ls output is cut to the inbox's names."
scene: {type: terminal, host: "root@srv1: /srv/inbox", prompt: "#", from: "shell-files-expansion on srv1, bash 5.2.37 (run Dec 21)"}
simulate:
  - caption: "printf '[%s]\\n' prints each word it gets in brackets. Unquoted, every space ends a word, so the name becomes three words."
    run:
      cmd: "printf '[%s]\\n' meeting notes draft.txt"
      out: |
        [meeting]
        [notes]
        [draft.txt]
      hl: {"[notes]": warn}
  - caption: "The real name also has brackets. Unquoted, bash reads ( as part of its own grammar, not as text, and stops before mv ever starts: a syntax error."
    run:
      cmd: mv meeting notes (draft).txt meeting-notes.txt
      out: |
        bash: -c: line 1: syntax error near unexpected token `('
        bash: -c: line 1: `mv meeting notes (draft).txt meeting-notes.txt'
      hl: {"syntax error near unexpected token": bad}
  - caption: "In single quotes everything is literal: spaces and brackets are just characters, and the whole name is one word."
    run:
      cmd: "printf '[%s]\\n' 'meeting notes (draft).txt'"
      out: "[meeting notes (draft).txt]"
      hl: {"[meeting notes (draft).txt]": ok}
  - caption: "Quote removal drops the quotes, and mv gets exactly two names. It never saw a quote. This is Task 3's command."
    run:
      cmd: "mv 'meeting notes (draft).txt' meeting-notes.txt; ls"
      out: |
        agenda.txt
        budget.csv
        invoice-0412.pdf
        meeting-notes.txt
        photo.jpg
      hl: {"meeting-notes.txt": ok}
```

**Task 3.** Rename `/srv/inbox/meeting notes (draft).txt` to `meeting-notes.txt` in the same folder. `mv old-name new-name` renames a file when both names are in the same folder:

```bash on:srv1
cd /srv/inbox
mv 'meeting notes (draft).txt' meeting-notes.txt
ls
```

### What happened

Unquoted (your Predict), bash refuses the line before running anything. It names the token, the piece of the line, where its grammar broke:

```text
bash: syntax error near unexpected token `('
```

Quoted, the name became one word and `mv` renamed it; `ls` shows `meeting-notes.txt`.

Spaces alone fail more quietly. Without the brackets (`mv meeting notes draft.txt x`), bash would have started `mv` with four separate names. With more than two, `mv` takes the last as a directory to move the others into, and stops with `mv: target 'x': No such file or directory`.

This is also why names with spaces break scripts. An unquoted `$name` is split again after expansion (step 3 of the table in Concepts), so careful scripts write `"$name"` (the linux-scripting module).

The two failures look different for a reason. A bracket breaks bash's grammar, so bash stops while reading the line and runs nothing: a syntax error is safe. A space only changes where words end, so the line is perfectly grammatical and runs, with the wrong number of arguments. The quiet failure is the dangerous one, because the command may succeed on the wrong files.

```quiz
question: "Which of these renames a file called my file.txt?"
choices:
  - text: "mv my\\ file.txt myfile.txt"
    correct: true
    why: "The backslash makes the space part of the word, so mv gets my file.txt and myfile.txt."
  - text: "mv my file.txt myfile.txt"
    why: "bash passes three names, my, file.txt and myfile.txt; mv treats the last as a target directory."
  - text: "mv (my file.txt) myfile.txt"
    why: "Brackets are shell grammar, not quotes; this is a syntax error."
```

## Part 4 — Which quotes stop which expansion

### The idea

The office's price list should say `Cost: $5 per user`. To bash, `$` means "a value goes here": `$HOME` is a variable, and `$5` is the fifth argument given to the shell itself (its fifth **positional parameter**). Your shell was started without arguments, so `$5` is empty. Typed inside double quotes, the dollar sign vanishes with the 5.

Double and single quotes both keep spaces together, but only single quotes keep a `$` as text.

That difference is what makes both worth having. Double quotes let you use a value safely: the variable or command output is put in, but kept as one word and never globbed. Single quotes let you say something exactly. Mixing them up fails in one of two directions: text you wanted literal gets rewritten, or a value you wanted gets left as its name.

### How it works

| Inside | `$var`, `$(cmd)` | `*`, `?` | spaces | `\` |
|---|---|---|---|---|
| nothing | expanded | expanded | split words | escapes the next character |
| `"double"` | expanded | literal | kept | escapes only `$`, the backtick, `"`, `\` and newline |
| `'single'` | literal | literal | kept | literal (a single quote can't appear inside) |

Read the table by row, from least protection to most. Inside double quotes, a backslash keeps its special meaning only before the dollar sign, the backtick, a double quote, another backslash or a newline; before any other character it stays in the text as typed ([bash(1), QUOTING](https://man7.org/linux/man-pages/man1/bash.1.html)). That is why a backslash in front of a dollar sign works as a one-character shield.

Two ways of running a command inside a line exist, the older backtick form and the dollar-and-parentheses form used here. The POSIX rationale says the newer form solves a problem of inconsistent behavior with backquotes: its example shows a backslash surviving inside the new form but lost inside backticks, and some valid scripts can't be embedded in backticks at all ([POSIX.1-2024 Rationale, C.2.6.3](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)).

<details class="deeper"><summary>Going deeper: a fourth kind of quote</summary>

Bash also has a dollar sign followed by single quotes. Inside it, backslash sequences are decoded the way the C language decodes them: backslash-n becomes a newline, backslash-t a tab, and so on ([bash(1), QUOTING](https://man7.org/linux/man-pages/man1/bash.1.html)). It was first implemented in several shells and is now standard: POSIX.1-2024 added it as the dollar-single-quotes quoting mechanism ([POSIX.1-2024 Rationale, C.2.2.4](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)).

</details>

Try it on three small cases. `$HOME` holds your home directory; `$(date +%A)` runs `date`, which with `+%A` prints today's weekday name, and puts that in the line:

```bash on:srv1
echo "$HOME" '$HOME' "\$HOME"
echo "today is $(date +%A)"
echo 'today is $(date +%A)'
```

```text
/root $HOME $HOME
today is Tuesday
today is $(date +%A)
```

(Your weekday will differ.) Line by line:

- `"$HOME"` became `/root`, root's home. `'$HOME'` stayed as typed. `"\$HOME"` stayed as typed too, because the backslash protected the `$`.
- In double quotes, `$(date +%A)` ran and its output replaced it.
- In single quotes, nothing ran: `echo` got the text exactly.

Double quotes are what you usually want around a variable: its value is used, but not split or globbed. Single quotes are for text that must arrive exactly as typed, like a price or a pattern for `grep` or `find`.

**Predict.** `echo "Cost: $5 per user"` prints what, exactly? Count the spaces after the colon.

```show
title: "The same text, three kinds of quoting"
text: "Step through what echo printed for the same kinds of text in double quotes, in single quotes and after a backslash."
simplifies: "Only lines this lab ran; the unquoted price is left out (Part 3 shows what splitting does). Your weekday will differ."
scene: {type: table, from: "shell-files-expansion, bash 5.2 on srv1 (Part 4, See it and Task 4)"}
tables:
  "what echo printed":
    columns: [you typed, "$ replaced?", echo printed]
    rows:
      - ["\"$HOME\"", "", ""]
      - ["'$HOME'", "", ""]
      - ["\"\\$HOME\"", "", ""]
      - ["\"today is $(date +%A)\"", "", ""]
      - ["'today is $(date +%A)'", "", ""]
      - ["\"Cost: $5 per user\"", "", ""]
      - ["'Cost: $5 per user'", "", ""]
simulate:
  - caption: "Double quotes keep the words together, but a $ still means a value goes here: the variable became root's home, /root."
    tables: {"what echo printed": {set: [["\"$HOME\"", "yes", /root]]}}
    mark: {"what echo printed": {"\"$HOME\"": info}}
  - caption: "Single quotes keep everything as typed. A backslash in double quotes protects just the next $."
    tables: {"what echo printed": {set: [["'$HOME'", "no", "$HOME"], ["\"\\$HOME\"", "no", "$HOME"]]}}
    mark: {"what echo printed": {"\"$HOME\"": null, "'$HOME'": ok, "\"\\$HOME\"": ok}}
  - caption: "The same goes for running a command inside the line (command substitution): in double quotes date ran, in single quotes nothing ran."
    tables: {"what echo printed": {set: [["\"today is $(date +%A)\"", "yes", today is Tuesday], ["'today is $(date +%A)'", "no", "today is $(date +%A)"]]}}
    mark: {"what echo printed": {"'$HOME'": null, "\"\\$HOME\"": null, "\"today is $(date +%A)\"": info, "'today is $(date +%A)'": ok}}
  - caption: "The price in double quotes: $5 is the shell's fifth argument (a positional parameter), which is empty. The 5 and the $ vanish, and two spaces are left side by side."
    tables: {"what echo printed": {set: [["\"Cost: $5 per user\"", "yes", "Cost:  per user"]]}}
    mark: {"what echo printed": {"\"today is $(date +%A)\"": null, "'today is $(date +%A)'": null, "\"Cost: $5 per user\"": bad}}
  - caption: "In single quotes the price arrives exactly as typed. That is the line Task 4 writes into the file."
    tables: {"what echo printed": {set: [["'Cost: $5 per user'", "no", "Cost: $5 per user"]]}}
    mark: {"what echo printed": {"'Cost: $5 per user'": ok}}
```

**Task 4.** Write the line `Cost: $5 per user` into `/root/answers/price`, exactly, dollar sign included. Try the double-quoted version first and look at the file. Each `>` replaces the file's contents, so the second `echo` overwrites the first:

```bash on:srv1
echo "Cost: $5 per user" > /root/answers/price
cat /root/answers/price
echo 'Cost: $5 per user' > /root/answers/price
cat /root/answers/price
```

### What happened

The first `cat` showed `Cost:  per user`: two spaces and no price. Bash replaced `$5` with the empty fifth parameter, which left the space before it and the space after it side by side, then removed the quotes. The single-quoted line reached `echo` untouched, and the second `cat` showed the price. `"\$5"` would also work, since the backslash keeps its meaning inside double quotes for `$`.

When a line behaves strangely, run it with `echo` in front, or after `set -x`, and look at the words bash really made.

Notice why this bug is easy to miss. Nothing failed: echo ran, the file was written, the exit status, the number a command ends with, was success. Bash's quote removal follows what the POSIX rationale calls its golden rule: a quote character is removed if it was special in the original word, and kept if it was literal ([POSIX.1-2024 Rationale, C.2.6.7](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)). So the file holds no trace of the quotes, or of the price; only reading the result, as cat did, shows the loss.

```quiz
question: "name='Q4 report.txt'. Which command opens that one file?"
choices:
  - text: "less \"$name\""
    correct: true
    why: "Double quotes expand $name and keep its space, so less gets one argument."
  - text: "less '$name'"
    why: "Single quotes stop the expansion: less looks for a file literally called $name."
  - text: "less $name"
    why: "Unquoted, the value is split at the space into Q4 and report.txt."
```

## Summary

- bash rewrites your line before any program starts. The program sees only the words bash made, never your pattern, braces or quotes.
- The rewriting has a fixed order: braces, then variables and command output, then word splitting, then globs, and last the quotes are removed.
- A glob finds names that exist and must match the whole name. If nothing matches, bash passes the pattern on unchanged.
- Braces make words whether or not the names exist. You made nine folders with one command that way.
- Spaces end a word and parentheses are part of bash's grammar, so a name that contains them needs quotes or backslashes.
- Double quotes keep spaces and stop globs, but still put in variables and command output. Single quotes keep everything as typed, which saved the dollar sign in your price list.
- Put echo in front of a command to see the words bash will pass, before a command that copies, moves or deletes.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Expansion | bash's rewriting of the words on a line before it runs the command | The shell rewrites your line first |
| Argument | One of the words bash hands to a program when it starts | The shell rewrites your line first |
| Word splitting | Cutting the result of an unquoted variable or command into separate words | The shell rewrites your line first |
| Quote removal | The last step, which takes away the quote characters | The shell rewrites your line first |
| Glob | A pattern that bash replaces with the matching file names | Part 1 |
| nullglob | A bash option that removes a pattern that matches nothing | Part 1 |
| Brace expansion | Making several words from a list or a range, whatever is on disk | Part 2 |
| Metacharacter | A character that is part of bash's own grammar, such as a pipe or a parenthesis | Part 3 |
| Quoting | Telling bash that characters are plain text: a backslash, single quotes or double quotes | Part 3 |
| Positional parameter | A numbered argument given to the shell itself, written as a dollar sign and a digit | Part 4 |
| Command substitution | Running a command inside a line and putting its output there | Part 4 |

## Verify

```console
labctl check shell-files-expansion
```

## Security lens

- A glob in a command run as root reaches every matching name, including ones an attacker created: a file named `-rf` in a folder where someone runs `rm *` becomes an option to `rm`.
- Notice it: `ls -la` before a wildcard `rm`, or `echo rm *` to see the words; names starting with `-` stand out.
- Stop it: write `./*` instead of `*` so every name starts with `./`, and put `--` before file names (`rm -- *`), which most GNU tools read as "no more options".
- Unquoted variables in scripts are split and globbed again: a file name with a space or a `*` from an untrusted source can make a script touch files it shouldn't. Quote every `"$var"`.
- The splitting characters themselves were once a weapon. McIlroy notes that the research system's su of his day resets `IFS` (the variable that holds them; see the first fold), which he calls the burglars' favorite shell variable, and leaves the current directory out of the search path ([McIlroy, A Research UNIX Reader](https://www.cs.dartmouth.edu/~doug/reader.pdf)). A privileged script should never trust the `IFS` or the search path it inherited.

## Further consideration

1. Braces generate names and globs match them. When would you want a command to fail if a pattern matches nothing, and how could a script make sure it does?
2. Single quotes keep everything literal, so how would you write a single quote inside a single-quoted string?

## Background

**bash.** Bash's manual page calls it a reimplementation and extension of the Bourne shell, the historical Unix command interpreter, with useful features taken from the Korn and C shells (ksh and csh). It was originally written by Brian Fox of the Free Software Foundation, and Chet Ramey of Case Western Reserve University is named as its current developer and maintainer in the FAQ written for Bash 5.3 ([Bash frequently asked questions (FAQ), A1](https://tiswww.case.edu/php/chet/bash/FAQ)). Its name, the Bourne-Again SHell, points back to Stephen Bourne's shell, which came with the seventh edition of research Unix (v7) and, as Doug McIlroy of Bell Labs puts it, almost overnight drove out the simple old shell ([McIlroy, A Research UNIX Reader](https://www.cs.dartmouth.edu/~doug/reader.pdf)).

**glob.** The reason glob was a separate program at all was memory. McIlroy records that the first Unix shell had to be pared back to fit in an 8K user space, with not even enough room to expand a star. That task was handed to another program, glob, signifying "global", written by Ritchie for the first edition (v1). Glob, written in the language B, was the first piece of mainline Unix software done in a higher-level language ([McIlroy, A Research UNIX Reader](https://www.cs.dartmouth.edu/~doug/reader.pdf)). By the sixth edition it lived at /etc/glob, and soon afterward it became part of the shell itself ([glob(7)](https://man7.org/linux/man-pages/man7/glob.7.html)).

**cp and mv.** Patterns also shaped the commands that receive them. cp and mv first worked on lists of from-to pairs, but the shell's star could not generate such lists, and mistyped lists all too often clobbered precious files. So both were cut back to one pair in the second edition, and mv learned to move files into a named directory; by the third edition both had converged to their present forms ([McIlroy, A Research UNIX Reader](https://www.cs.dartmouth.edu/~doug/reader.pdf)). Task 1's "many files, then a directory" line is that present form, and it works only because a glob produces a plain list of names.

## Reference

- [GNU Bash manual, §3.5 Shell Expansions](https://www.gnu.org/software/bash/manual/bash.html#Shell-Expansions): the order of expansions (Concepts); §3.5.1 brace expansion (Part 2); §3.5.7 word splitting and §3.5.8 filename expansion, `nullglob` and `dotglob` (Parts 1 and 3); §3.5.9 quote removal
- [GNU Bash manual, §3.1.2 Quoting](https://www.gnu.org/software/bash/manual/bash.html#Quoting): the backslash, single and double quotes and what stays special in each (Parts 3 and 4)
- [GNU Bash manual, §2 Definitions](https://www.gnu.org/software/bash/manual/bash.html#Definitions): metacharacters and words (Part 3)
- [GNU Bash manual, §4.3.1 The Set Builtin](https://www.gnu.org/software/bash/manual/bash.html#The-Set-Builtin): `set -x` (Concepts)
- [date(1)](https://man7.org/linux/man-pages/man1/date.1.html): `+%A`, the weekday's full name (Part 4)
- [glob(7)](https://man7.org/linux/man-pages/man7/glob.7.html): `*`, `?`, `[...]`, `[!...]` and the leading-dot rule (Part 1); also /etc/glob in UNIX V6 becoming a shell built-in (Background), the original empty-list rule against POSIX's unchanged pattern, slashes never matched by wildcards, and ranges following the locale's collating order
- [bash(1), GNU Bash 5.3 manual page](https://man7.org/linux/man-pages/man1/bash.1.html): bash as a reimplementation of the Bourne shell with ksh and csh features; which expansions can add words; brace expansion being strictly textual, needing a comma or range, unsorted, zero-padded ranges; nullglob and failglob; PS4; the backslash inside double quotes; a single quote never inside single quotes; dollar-single-quotes (Concepts, Parts 1 to 4, Background)
- [Bash FAQ](https://tiswww.case.edu/php/chet/bash/FAQ), hosted at Case Western Reserve University: A1, Brian Fox as the original author and Chet Ramey as maintainer; D2, bash's braces against csh's (Background, Part 2)
- M. Douglas McIlroy, [A Research UNIX Reader: Annotated Excerpts from the Programmer's Manual, 1971-1986](https://www.cs.dartmouth.edu/~doug/reader.pdf), Bell Labs: the Bourne shell in v7, glob as a separate program in v1 because of the 8K shell, cp and mv cut back to one pair, su resetting `IFS` (Security lens, Background)
- [POSIX.1-2024 Rationale, Shell and Utilities](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html): C.2.2 on why few characters are special, C.2.2.2 on mixing quote kinds, C.2.2.4 on dollar-single-quotes, C.2.6 on optional brace expansion before all other expansions and the history of `IFS`, C.2.6.3 on the dollar-parentheses form, C.2.6.7 on quote removal's golden rule, C.2.14.3 on when patterns are matched against the disk (Concepts, Parts 1 to 4)
- [locale(7)](https://man7.org/linux/man-pages/man7/locale.7.html): what a locale is (Part 1)
- [execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html): ARG_MAX, the Linux argument-space limit and `E2BIG` (Part 1 fold)
- [POSIX find](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html): -exec ... + sets kept under ARG_MAX (Part 1 fold)
- [GNU Coreutils manual, Common options](https://www.gnu.org/software/coreutils/manual/html_node/Common-options.html): `--` ends the options (Security lens)
