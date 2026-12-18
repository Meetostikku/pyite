# How bash expands a line: globs, braces and quotes

## Before you start

- `shell-files-tree`: absolute and relative paths, hidden files, `ls -l`.
- `shell-first-steps-commands`: `cp`, `mv`, `rm`, `mkdir`.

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

### Seeing what bash will run

Two safe ways to test a pattern before `cp`, `mv` or `rm` act on it:

- **`echo` in front.** `echo` just prints its arguments. So `echo rm *.log` shows exactly the words bash would give `rm`, and removes nothing.
- **`set -x`.** After it, bash prints every command after expansion, with a `+` in front, before running it. `set +x` turns that off.

## Part 1 — Globs: patterns for names that exist

### The idea

`/srv/photos` holds 25 files from two years, in three formats, plus some backups. Typing the nine names you want is slow and error-prone. A **glob** is a pattern that bash matches against the names in a directory, the way a library catalogue lets you ask for "every title starting with *Net*". (The name comes from `/etc/glob`, the early Unix program that once did this job; glob(7) tells the story.)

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

### How it works

`{a,b,c}` becomes three words, each with whatever is written before and after the braces: `x{a,b,c}y` gives `xay xby xcy`. Then three more forms:

- **Two sets multiply:** `{alpha,beta}/{docs,src}` gives 2 × 2 = 4 words.
- **A range counts:** `{1..5}` is `1 2 3 4 5`.
- **An empty item is allowed**, which makes a handy backup idiom: `cp file{,.bak}` is `cp file file.bak`.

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
text: "Step through brace expansion of the projects path. Nothing on disk is read."
simplifies: "Only brace expansion is shown; the other expansions find nothing to do in this word."
stage:
  nodes:
    bash: {at: [60, 120], kind: server, label: "bash"}
    mkdir: {at: [400, 120], icon: "⚙", label: "mkdir -p"}
  links:
    - bash-mkdir
tables:
  "words after expansion":
    columns: [project, folders]
    rows: []
simulate:
  - caption: "bash finds two brace lists in /srv/projects/{alpha,beta,gamma}/{docs,src,tests}. It expands the first, keeping the rest of the word around each item."
    tables: {"words after expansion": {set: [[alpha, "{docs,src,tests}"], [beta, "{docs,src,tests}"], [gamma, "{docs,src,tests}"]]}}
  - caption: "Then it expands the second list inside each of those words: three times three."
    tables: {"words after expansion": {set: [[alpha, "docs src tests"], [beta, "docs src tests"], [gamma, "docs src tests"]]}}
  - caption: "mkdir -p receives nine paths and makes each one, with any missing parents. No directory had to exist first."
    send: [{from: bash, to: mkdir, label: "9 arguments", color: "#2b8a3e"}]
```

**Predict.** How many words does `echo {a,b}{1,2,3}` print, and in what order?

**Task 2.** Make the `docs`, `src` and `tests` folders for the projects `alpha`, `beta` and `gamma` under `/srv/projects`, in one command. Check the words with `echo` first; `mkdir -p` makes each directory and any missing parents; then `ls` lists what you made:

```bash on:srv1
echo /srv/projects/{alpha,beta,gamma}/{docs,src,tests}
mkdir -p /srv/projects/{alpha,beta,gamma}/{docs,src,tests}
ls /srv/projects/*
```

### What happened

The `echo` line printed nine paths: 3 projects × 3 folders. `mkdir -p` made each one, and `-p` also made `/srv/projects` and the three project folders on the way. Then `ls /srv/projects/*` used a glob on the result: the projects now exist, so a pattern can find them, and `ls` listed the three folders inside each.

Braces make words, globs find names, and that order (braces first) is why the two combine so well.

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

A file called `meeting notes (draft).txt` contains spaces and brackets. Typed as it is, bash sees three words and a bracket it doesn't expect, long before `mv` could look for any file.

### How it works

Quoting tells bash "this is all one word, and these characters are just text". Three ways do it:

| Quoting | Example | Effect |
|---|---|---|
| backslash | `meeting\ notes\ \(draft\).txt` | the next character only loses its special meaning |
| single quotes | `'meeting notes (draft).txt'` | everything inside is literal |
| double quotes | `"meeting notes (draft).txt"` | literal, except `$`, `` ` `` and `\` (Part 4) |

Tab completion writes the backslashes for you: type `mv /srv/inbox/mee` and press Tab.

**Predict.** What will bash say if you run `mv meeting notes (draft).txt meeting-notes.txt` in `/srv/inbox` without quotes?

```show
title: "Where bash cuts the line"
text: "Step through the same mv line, unquoted and quoted."
simplifies: "Only word splitting at the shell's metacharacters is shown, not the later expansions."
stage:
  nodes:
    bash: {at: [60, 120], kind: server, label: "bash"}
    mv: {at: [400, 120], icon: "⚙", label: "mv"}
  links:
    - bash-mv
tables:
  "words bash sees":
    columns: [n, word]
    rows: []
simulate:
  - caption: "Unquoted: bash splits mv meeting notes (draft).txt meeting-notes.txt at each space and stops at the (, which it reads as grammar."
    tables: {"words bash sees": {set: [["1", mv], ["2", meeting], ["3", notes], ["4", "( ← syntax error"]]}}
    ports: {bash:mv: {text: "never starts", tone: bad}}
  - caption: "Quoted: 'meeting notes (draft).txt' is one word. Quote removal drops the quotes, and mv gets two names."
    tables: {"words bash sees": {set: [["2", "meeting notes (draft).txt"], ["3", meeting-notes.txt]], del: ["4"]}}
    ports: {bash:mv: null}
  - caption: "bash starts mv with the two arguments. mv renames the file; it never saw a quote. The quoted line is the one that works, and it is Task 3's command."
    send: [{from: bash, to: mv, label: "2 arguments", color: "#2b8a3e"}]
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

This is also why names with spaces break scripts. An unquoted `$name` is split again after expansion (step 3 of the table in Concepts), so careful scripts write `"$name"` (module 33).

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

### How it works

| Inside | `$var`, `$(cmd)` | `*`, `?` | spaces | `\` |
|---|---|---|---|---|
| nothing | expanded | expanded | split words | escapes the next character |
| `"double"` | expanded | literal | kept | escapes only `$`, `` ` ``, `"`, `\` and newline |
| `'single'` | literal | literal | kept | literal (a single quote can't appear inside) |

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
text: "Step through what echo receives for Cost: $5 per user."
simplifies: "An interactive shell has no positional parameters, so $5 is empty; other expansions in the line are left out."
stage:
  nodes:
    bash: {at: [60, 120], kind: server, label: "bash"}
    echo: {at: [400, 120], icon: "⚙", label: "echo"}
  links:
    - bash-echo
tables:
  "what echo gets":
    columns: [you type, echo prints]
    rows: []
simulate:
  - caption: "No quotes: $5 expands to nothing, and the words are split, so echo gets Cost: and per and user."
    send: [{from: bash, to: echo, label: "Cost: per user", color: "#c92a2a"}]
    tables: {"what echo gets": {set: [["echo Cost: $5 per user", "Cost: per user"]]}}
  - caption: "Double quotes keep the spaces, but $ still means a variable: one word with the 5 missing."
    send: [{from: bash, to: echo, label: "Cost:  per user", color: "#c92a2a"}]
    tables: {"what echo gets": {set: [["echo \"Cost: $5 per user\"", "Cost:  per user"]]}}
  - caption: "Single quotes: nothing inside is expanded. echo gets the text exactly, dollar sign and all."
    send: [{from: bash, to: echo, label: "Cost: $5 per user", color: "#2b8a3e"}]
    tables: {"what echo gets": {set: [["echo 'Cost: $5 per user'", "Cost: $5 per user"]]}}
  - caption: "Only the single-quoted line keeps the price. That is the one to write into the file in Task 4."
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

## Verify

```console
labctl check shell-files-expansion
```

## Security lens

- A glob in a command run as root reaches every matching name, including ones an attacker created: a file named `-rf` in a folder where someone runs `rm *` becomes an option to `rm`.
- Notice it: `ls -la` before a wildcard `rm`, or `echo rm *` to see the words; names starting with `-` stand out.
- Stop it: write `./*` instead of `*` so every name starts with `./`, and put `--` before file names (`rm -- *`), which most GNU tools read as "no more options".
- Unquoted variables in scripts are split and globbed again: a file name with a space or a `*` from an untrusted source can make a script touch files it shouldn't. Quote every `"$var"`.

## Further consideration

1. Braces generate names and globs match them. When would you want a command to fail if a pattern matches nothing, and how could a script make sure it does?
2. Single quotes keep everything literal, so how would you write a single quote inside a single-quoted string?

## Reference

- [GNU Bash manual, §3.5 Shell Expansions](https://www.gnu.org/software/bash/manual/bash.html#Shell-Expansions): the order of expansions (Concepts); §3.5.1 brace expansion (Part 2); §3.5.7 word splitting and §3.5.8 filename expansion, `nullglob` and `dotglob` (Parts 1 and 3); §3.5.9 quote removal
- [GNU Bash manual, §3.1.2 Quoting](https://www.gnu.org/software/bash/manual/bash.html#Quoting): the backslash, single and double quotes and what stays special in each (Parts 3 and 4)
- [GNU Bash manual, §2 Definitions](https://www.gnu.org/software/bash/manual/bash.html#Definitions): metacharacters and words (Part 3)
- [GNU Bash manual, §4.3.1 The Set Builtin](https://www.gnu.org/software/bash/manual/bash.html#The-Set-Builtin): `set -x` (Concepts)
- [date(1)](https://man7.org/linux/man-pages/man1/date.1.html): `+%A`, the weekday's full name (Part 4)
- [glob(7)](https://man7.org/linux/man-pages/man7/glob.7.html): `*`, `?`, `[...]`, `[!...]` and the leading-dot rule (Part 1)
- [GNU Coreutils manual, Common options](https://www.gnu.org/software/coreutils/manual/html_node/Common-options.html): `--` ends the options (Security lens)
