# What the shell does with a command line

## Before you start

- `shell-primer`: read it first. Its section "How bash reads a line" lists bash's steps and walks one `grep` line through them. This lesson keeps that list and goes underneath it: why each step exists, what the shell does between "find the command" and "run it", and how each step shows when it goes wrong.
- `systemd-primer` (helpful, not required): process 1, and parent and child processes.
- `bash-primer` (helpful, not required): what a script is and how to run one.

You type the commands shown here in the labs named next to them, or on your own Debian or Red Hat Enterprise Linux (RHEL) machine.

This is a reading, not a lab. Nothing here needs a network, so the lesson starts nothing. The three step-through cards are worked from the rules in the GNU Bash Reference Manual, version 5.3, and the Linux manual pages, not from a recorded run, and each card says so.

Along the way the lesson tells some of the history: what problem each piece solved. Who built it and when is collected in the Background section near the end. Much of today's behavior makes more sense once you know it began as a quick fix in early Unix, or as a compromise between rival shells when the Portable Operating System Interface (POSIX) standard was written. Where no source says why a rule is the way it is, the lesson says so rather than guessing.

## The big picture

When you press Enter, bash does not just "run what you typed". It works through a fixed list of steps, and the GNU Bash Reference Manual (the bash manual, from here on) writes that list down in its section on shell operation. In short, the shell:

1. reads a line;
2. cuts it into words and operators, following the quoting rules, and replaces aliases;
3. groups those pieces into commands;
4. expands each word, in a fixed order;
5. sets up redirections and removes them from the word list;
6. runs the command;
7. usually waits for it and collects its exit status.

Every surprise you will meet at a prompt lives in one of those steps. "It printed a star", "it said command not found", "the file with a space vanished", "cd did nothing": each has one step to blame. The rest of this lesson takes the steps in order and, for each one, asks two questions. What does the manual say happens? And what would you see if it went wrong?

**The loop is older than bash.** Dennis Ritchie of Bell Laboratories, one of the authors of Unix, summed up how a shell runs a command in a paper first presented in September 1979. The shell reads a line, creates a child with fork, the child calls in the command with exec, the parent waits for the child to exit, and the shell goes back to reading. That is steps 1 and 6 to 7 of the list above; bash's word handling fills the middle.

Ritchie calls one early decision crucial to everything after it: the shell was a user-level program stored in a file, "rather than a part of the operating system" ([Ritchie, 1979](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html)). Bash is one such program: your login could start a different shell instead.

**What bash is meant to match.** Bash is meant to be a conformant implementation of the Shell and Tools part of the POSIX standard, and it adds features from the Korn shell and the C shell ([Bash manual, What is Bash?](https://tiswww.case.edu/php/chet/bash/bashref.html)). The manual calls bash "largely compatible with sh", the older Unix shell it descends from, and several rules below are that compatibility showing through.

<details class="deeper"><summary>Going deeper: the shell before fork existed</summary>

Ritchie describes the very first shell, on the PDP-7 computer where Unix began in 1969. There were exactly two processes, one per terminal, and no fork, wait or exec. The shell read a line, opened the command's file and copied a small bootstrap program to the top of memory, which loaded the command over the shell itself. When the command finished, its exit call made the system read a fresh copy of the shell back in. The shell could keep no memory between commands, and it could run neither background jobs nor command files. Redirection with the less-than and greater-than signs came soon: in that loop, the shell just replaced its standard input or output with the file before loading the command ([Ritchie, 1979](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html)).

</details>

```mermaid
flowchart TD
  A["read a line"] --> B["words and operators<br/>(aliases replaced)"]
  B --> C["parse into commands"]
  C --> D["expand each word<br/>(fixed order)"]
  D --> E["find the command"]
  E --> F["fork a child, set up<br/>redirections, exec"]
  F --> G["wait, store $?"]
```

## Concepts for this lesson

Each term below names one piece of the loop: what bash reads, what it rewrites, what it runs and what comes back. Keep them at hand; the sections that follow use them without stopping to define them again.

- **Token**: one unit the shell reads, either a **word** (`ls`, `~/logs/*.log`) or an **operator** (`|`, `>`, `;`, `&&`).
- **Metacharacter**: a character that ends a word when it isn't quoted: space, tab, newline, and `| & ; ( ) < >`.
- **Expansion**: a rewrite of a word before the command runs, such as `~` becoming your home folder.
- **Builtin**: a command built into bash itself, such as `cd` or `type`, which runs without starting another program.
- **Process**: a running program, with its own memory, its own current folder and its own open files. A **child** is a process another one created.
- **Environment**: the list of `name=value` strings handed to a new program when it starts.
- **Exit status**: the number from 0 to 255 a command hands back; 0 means success.
- **Subshell**: a copy of the shell, running as a separate process.

## Reading the line: words, operators and quotes

**The plain idea.** Before bash can do anything clever, it has to know where one word ends and the next begins. It reads characters left to right and cuts at metacharacters. `ls -l /tmp>out` is five tokens, `ls`, `-l`, `/tmp` and `> out`'s two parts, because `>` ends a word even without a space around it.

A good picture is a clerk sorting a typed form. The clerk first separates the entries, then looks at what each entry says. The analogy stops at quotes: a quote is an instruction to the clerk about *how* to read, and it disappears from the form before anyone else sees it.

The bash manual has four ways to quote, and each turns off a different amount:

| Quoting | What it keeps literal | What still works inside |
|---|---|---|
| `\x` (backslash) | the one next character | nothing to switch off: it is one character |
| `'...'` (single quotes) | every character | nothing; a single quote can't appear inside, not even after a backslash |
| `"..."` (double quotes) | every character except `$`, `` ` `` and `\` (and `!` when history expansion is on) | variables, `$(...)`, `$((...))`; a backslash only before `$`, `` ` ``, `"`, `\` or a newline |
| `$'...'` (dollar-single quotes) | like single quotes | backslash escapes such as `\n` and `\t`, decoded the way the C language does |

History expansion, in the table, is bash's way of recalling earlier commands with an exclamation mark; it is on in an interactive shell by default. The important line is double quotes. They stop word splitting and filename expansion, but they do *not* stop the expansions that start with `$`. That is exactly why `"$HOME"` is the safe way to write a variable: its value arrives, but nothing then cuts it up.

**Why there are four kinds, not one.** Each kind solves a different problem, and the price is that you must pick the right one. Single quotes are the simplest promise, "nothing in here is special", and the cost is that a single quote can never appear inside them.

The POSIX Rationale volume, the standard's own explanation of its choices, shows the way round it: end the quoted part, add a backslash-quoted single quote, and start a new quoted part. It works because one word can be glued together from pieces quoted in different ways ([POSIX Rationale, C.2.2.2](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)). In this lesson's own reading, double quotes serve the opposite need, a value that arrives whole.

Dollar-single quotes were added to the POSIX standard only in its 2024 edition; the Rationale stresses that they are a quoting mechanism, not an expansion, so they lose their meaning inside double quotes.

**Aliases are replaced here, while reading.** The manual says alias expansion happens in this tokenizing step. When the first word of a command is an unquoted word matching an alias, bash swaps in the alias's text and reads that text as if you had typed it. This early timing explains a rule that surprises people: an alias defined on a line takes effect from the *next* line, because the rest of the current line was already read.

**Why aliases exist, and what they cost.** The POSIX Rationale is candid: the alias capability was standardized "because it is widely used in historical implementations by interactive users". It places alias substitution inside token recognition, which "makes it clear that it precedes all of the word expansion steps" ([POSIX Rationale, C.2.3.1](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)).

What you buy is a cheap shorthand for typing. What it costs is that an alias is plain text pasted in before any rule applies: it can't take arguments, and it changes meaning depending on when the line was read. The bash manual draws the conclusion itself: "For almost every purpose, shell functions are preferable to aliases" ([Bash manual, Aliases](https://tiswww.case.edu/php/chet/bash/bashref.html)).

```quiz
question: "You type alias ll='ls -l'; ll on one line, in a shell where no ll existed before. What happens to the ll after the semicolon?"
choices:
  - text: "bash doesn't run it as the alias: the whole line was read before the alias was defined, so ll is searched for as a command"
    correct: true
    why: "Aliases are replaced while the line is read. The manual says a definition takes effect from the next line read, not on its own line."
  - text: "It runs ls -l, because the alias is defined first, from left to right"
    why: "Running happens left to right, but reading, where aliases are replaced, happened for the whole line before anything ran."
  - text: "bash rejects the line as a syntax error"
    why: "The line is valid. Only the second ll isn't replaced, because it was read too early."
```

## The expansion order

**The plain idea.** After cutting the line into words, bash rewrites each word in a fixed order, like an assembly line where each station does one job. (This lesson calls these five steps **stations**, to keep them apart from the seven steps of the whole loop.) Your program receives only what comes off the end of the line. The order matters because a later station works on what an earlier one produced.

The bash manual lists the order like this:

1. **Brace expansion**: `file{1,2}` becomes `file1 file2`. The names need not exist.
2. **Tilde, parameter and variable, arithmetic, and command substitution**, done together, left to right through the word: `~` becomes a home folder, `$NAME` a value, `$((2+3))` a number, `$(cmd)` the command's output.
3. **Word splitting**: unquoted results of step 2 are cut wherever they contain a character from the `IFS` variable (by default space, tab and newline).
4. **Filename expansion** (globbing): an unquoted `*`, `?` or `[` makes the word a pattern, replaced by the sorted names that match.
5. **Quote removal**: the quote characters you typed are deleted.

Two facts from the manual prevent most confusion. First, only brace expansion, word splitting and filename expansion can turn one word into several; the others turn one word into one word. Second, word splitting only looks at the *results* of step 2 that were not inside double quotes. Words you typed are never split again.

**Why splitting touches only expansion results.** The rule replaced an older one. The POSIX Rationale says earlier shells used the splitting characters on every word, and that this had "severe problems because the shell can no longer parse its own script", along with "important security implications" ([POSIX Rationale, C.2.6](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)). Picture a script that sets the splitting characters to a comma to read a file of comma-separated values: under the old rule, every comma in the script's own commands would start cutting words too.

Limiting splitting to the results of station 2 keeps your typed line meaning what it says. The price is the trap this lesson keeps returning to: a value with spaces, unquoted, still gets cut.

**Why the stations come in this order.** The Rationale gives reasons for two of the slots. Brace expansion, where a shell has it, must run before all the standard expansions. A variant that ran it after splitting was considered and rejected, because a variable's value could then turn into braces and expand by surprise.

Tilde expansion was once proposed to run first, but this is not what known historical shells did, and a home folder whose name held a dollar sign would have been expanded again. The Korn shell once split and globbed a tilde's result; the Rationale calls that "at best redundant and at worst" a way to turn a correct path into wrong ones, and the 2024 standard follows newer Korn shells in not doing it.

```show
title: Two lines, station by station
text: "Watch ls ~/logs/*.log and echo \"$HOME\" $((2+3)) go through bash's expansions. Each row is one word as you typed it."
simplifies: "Worked by hand from the bash manual's rules, not a recorded run. HOME=/home/alice and the two files app.log and web.log in ~/logs are an example. Steps 1 and 2 of the manual's order are one column each; chips shorten paths with …."
scene:
  type: lanes
  from: "GNU Bash Reference Manual 5.3, 3.5 Shell Expansions (3.5.1 to 3.5.9), rules applied by hand"
  lanes: [{a1: "line A, word 1"}, {a2: "line A, word 2"}, {b1: "line B, word 1"}, {b2: "line B, word 2"}, {b3: "line B, word 3"}]
  slots: [{typed: "0 as typed"}, {brace: "1 braces"}, {lr: "2 ~ $ $(( )) $( )"}, {split: "3 word splitting"}, {glob: "4 filename expansion"}, {quote: "5 quote removal"}, {gets: "the command gets"}]
simulate:
  - caption: "bash has cut each line at its spaces. Line A has two words and line B has three. None of them contains braces, so station 1 changes nothing."
    pins: {now: brace}
    mark: {a1.typed: ls, a2.typed: "~/logs/*.log", b1.typed: echo, b2.typed: "\"$HOME\"", b3.typed: "$((2+3))", a2.brace: {text: no braces, tone: muted}}
  - caption: "Station 2, left to right. The ~ at the start of word A2 becomes HOME's value. \"$HOME\" becomes the value, with the quotes still there. $((2+3)) becomes 5."
    pins: {now: lr}
    mark: {a2.lr: "/home/alice/logs/*.log", b2.lr: "\"/home/alice\"", b3.lr: {text: "5", tone: info}}
  - caption: "Word splitting looks only at unquoted results of station 2. The 5 is unquoted but holds no space, so it stays one word. \"/home/alice\" is quoted, and the manual treats the result of a tilde as quoted too."
    pins: {now: split}
    mark: {b2.split: {text: "quoted: not split", tone: muted}, b3.split: {text: "no IFS character", tone: muted}, a2.split: {text: "~ result: not split", tone: muted}}
  - caption: "Filename expansion. Word A2 still has an unquoted *, which came from what you typed, not from the tilde. bash replaces the pattern with the matching names, sorted: two words now."
    pins: {now: glob}
    mark: {a2.glob: {text: "app.log + web.log", tone: info}, b2.glob: {text: "no * ? [", tone: muted}}
  - caption: "Quote removal deletes the two quote characters you typed around $HOME. Quotes that came out of an expansion would stay; there are none here."
    pins: {now: quote}
    mark: {b2.quote: {text: /home/alice, tone: ok}}
  - caption: "ls receives two arguments, …/logs/app.log and …/logs/web.log, and never sees a ~ or a *. echo receives /home/alice and 5, and prints them separated by one space."
    pins: {now: gets}
    mark: {a1.gets: ls, a2.gets: {text: "2 full paths", tone: ok}, b1.gets: echo, b2.gets: {text: /home/alice, tone: ok}, b3.gets: {text: "5", tone: ok}}
```

**Command substitution runs a whole command.** The manual says bash runs the command inside `$(...)` in a subshell and puts its standard output in place, with any trailing newlines deleted. So `$(date)` costs a new process, and an output with spaces is split at station 3 unless you write `"$(date)"`.

**A glob that matches nothing.** If no file matches, the manual says the word is left unchanged. The program then receives the literal pattern, with its star. Two shell options change this. `nullglob` removes the word, and `failglob` makes bash print an error and not run the command at all. Both are off by default.

With the default, a mistyped pattern shows up as an error from the program rather than being silently dropped. The catch is in scripts, where a loop over a pattern that matches nothing runs once, on the pattern text itself. Watch for a file name with a star in an error message; it tells you station 4 found nothing.

<details class="deeper"><summary>Going deeper: two syntaxes the standard chose on purpose</summary>

**Command substitution.** The older form wraps the command in backquotes. The POSIX Rationale says the dollar-parenthesis form "solves a problem of inconsistent behavior when using backquotes": backslashes inside backquotes are handled differently, and some valid scripts, such as one containing a backquote in a comment or a here-document (input text written inside the script itself), can't be put inside backquotes at all. It therefore advises against backquotes for new scripts that nest substitutions. The bash manual keeps backquotes "for backwards compatibility" and prefers the POSIX form ([Bash manual, Major Differences From The Bourne Shell](https://tiswww.case.edu/php/chet/bash/bashref.html)).

**Arithmetic.** The Rationale says arithmetic was made a dollar expansion because "the shell is traditionally a macro language": a new dollar form extended the existing model instead of inventing a new one. An early draft used a dollar sign with square brackets; it lost because "the 1988 KornShell had already implemented" the double-parenthesis form ([POSIX Rationale, C.2.6.4](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)).

**Splitting characters.** With the default space, tab and newline, field splitting behaves like the System V shell; other characters give the Korn shell's behavior, which the Rationale says came from the way the original awk split fields.

</details>

<details class="deeper"><summary>Going deeper: where bash and POSIX differ</summary>

The POSIX standard, Issue 8 of 2024, defines the shell that `sh` scripts are written for. Its word expansions are the same list without brace expansion: tilde, parameter, command substitution and arithmetic from beginning to end, then field splitting (its name for word splitting), pathname expansion and quote removal. POSIX allows an "implementation-defined" expansion of words with braces and commas, applied before all the others. That is the slot bash's brace expansion fills, so a script that relies on `{a,b}` is a bash script, not a portable `sh` one.

The manual also lists process substitution, `<(cmd)`, which bash performs at the same time as station 2 on systems that support it. The `"$@"` parameter and arrays written as `"${name[@]}"` are the documented exceptions to "one word in, one word out" at station 2.

</details>

```quiz
question: "In a folder with no .txt files, a script runs ls *.txt. What happens, with bash's default options?"
choices:
  - text: "ls receives the word *.txt, star included, and reports that no such file exists"
    correct: true
    why: "A pattern that matches nothing is left unchanged unless nullglob or failglob is set, so the program gets the literal text."
  - text: "ls receives no arguments and lists the whole folder"
    why: "That is what nullglob does, and it's off by default."
  - text: "bash refuses to run ls and prints an error"
    why: "Only with failglob set. By default bash passes the pattern through."
```

## Finding the command

**The plain idea.** Once the words are final, the first one names the command. bash has several places a name can come from, and it checks them in a fixed order, stopping at the first match. It is like asking for "Sam" at a front desk: the receptionist checks the nickname list first, then the people in the building, and only then looks Sam up in the city directory. The analogy stops at one point: bash remembers where it found a program last time, and a real receptionist doesn't trust that memory blindly. bash, by default, does.

The search, from the manual's sections on aliases and on command search:

1. **Alias**: already replaced while reading the line (previous section).
2. **Function**: a named group of commands defined in this shell.
3. **Builtin**: a command inside bash.
4. **The hash table**: bash's memory of the full path where it last found each program.
5. **A `PATH` search**: each folder in `PATH`, in order, for an executable file with that name. A found path goes into the hash table.

If the name contains a slash, as in `./backup.sh` or `/usr/bin/ls`, bash skips the search entirely and runs that exact file. If the search fails, bash looks for a function called `command_not_found_handle`. Without one, bash prints an error and returns exit status 127.

**Why functions come before builtins.** Older shells searched the other way round: builtins first, then functions, then the path. The POSIX Rationale names the problem with that. You can't know in advance which commands a given shell has built in, so you can't reliably replace one with a function; "a function named cd cannot be written for many historical systems". The standard's order instead lets only the special builtins (a small set, listed in the last fold of this section) win outright and gives the programmer "full control" over the rest ([POSIX Rationale, C.2.9.1](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)). The trade-off is the one the alias card shows: whatever you or a startup file defines can quietly stand in front of the real program.

**Why `cd` has to be a builtin.** The chdir(2) manual page says changing the folder changes it for the *calling process*, and a child created by fork inherits its parent's folder. If `cd` were a separate program, it would change its own folder, exit, and leave your shell exactly where it was. The bash manual puts it generally: builtins exist for things "impossible or inconvenient to obtain with separate utilities".

The Unix authors found this out by accident. Ritchie recalls that soon after fork was added, "in the midst of our jubilation", the chdir command stopped working. In the old system it had been an ordinary command that changed the folder of the one process attached to the terminal. Under fork it correctly changed the folder of the child made to run it, "but this process promptly terminated and had no effect whatsoever on its parent shell". The fix was to make chdir "a special command, executed internally within the shell", and Ritchie notes that login had the same property ([Ritchie, 1979](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html)).

```show
title: "ls is an alias and a program: who wins?"
text: "Someone ran alias ls='ls -F'. Watch how bash resolves ls /tmp, and how a backslash skips the alias."
simplifies: "Worked from the bash manual's rules, not a recorded run. The alias is the manual's own example; /usr/bin/ls is where ls was in shell-environment-docs. Reserved words (if, time) are left out of the search."
scene:
  type: table
  from: "bash manual 5.3, 3.7.2 and 6.6 (alias ls='ls -F'); /usr/bin/ls as in shell-environment-docs"
tables:
  "how bash resolves ls":
    columns: [order, bash checks, result]
    rows:
      - ["1", "alias (while reading)", "?"]
      - ["2", "function", "?"]
      - ["3", "builtin", "?"]
      - ["4", "hash table", "?"]
      - ["5", "PATH folders, in order", "?"]
simulate:
  - caption: "You type ls /tmp. While reading the line, bash sees that the first word, ls, is an unquoted alias name, and swaps in the alias's text."
    tables: {"how bash resolves ls": {set: [["1", "alias (while reading)", "ls becomes ls -F"]]}}
    mark: {"how bash resolves ls": {"1": warn}}
  - caption: "The replacement starts with ls again. The manual says a word identical to the alias being expanded is not expanded a second time, so the line is now ls -F /tmp."
    mark: {"how bash resolves ls": {"1": info}}
  - caption: "No function and no builtin is called ls, so bash moves on to programs on disk."
    tables: {"how bash resolves ls": {set: [["2", "function", "none"], ["3", "builtin", "not a builtin"]]}}
    mark: {"how bash resolves ls": {"2": muted, "3": muted}}
  - caption: "First use in this shell: the hash table has no ls yet, so bash searches each PATH folder in order. The first executable file called ls is /usr/bin/ls. bash remembers it."
    tables: {"how bash resolves ls": {set: [["4", "hash table", "empty: search PATH"], ["5", "PATH folders, in order", "/usr/bin/ls, now remembered"]]}}
    mark: {"how bash resolves ls": {"5": ok}}
  - caption: "Now you type \\ls /tmp. The backslash quotes the word, and only unquoted words are checked for aliases, so no -F is added. The hash table answers at once."
    tables: {"how bash resolves ls": {set: [["1", "alias (while reading)", "skipped: \\ls is quoted"], ["4", "hash table", "hit: /usr/bin/ls"]]}}
    mark: {"how bash resolves ls": {"1": muted, "4": ok, "5": muted}}
  - caption: "The same program ran both times, once with -F added and once without. type -a ls would list the alias first and the file after it: that is how you spot an alias hiding a program."
    mark: {"how bash resolves ls": {"1": warn, "5": ok}}
```

**Asking the shell instead of guessing.** You run these in `shell-environment-docs` on `srv1`, or on any Linux machine with bash:

```text
type -a ls
command -v ls
```

- `type` is a builtin that says how each name "would be interpreted if used as a command name".
- `-a` lists every match, in the order bash would try them: aliases, reserved words, functions, builtins, then each file found in `PATH`. Without `-a`, `type` shows only the one that would run.
- `ls` is the name to look up. You may give several names.
- `command -v` prints a single word: the command name or the file path bash would use. It is the short answer a script can test, because it returns a non-zero status when the name isn't found. The POSIX Rationale says the -v and -V options were added to cover what three historical tools each did their own way: type in the System V shell, whence in the Korn shell and which in the C shell. Since those disagreed, POSIX extended the command utility and left the three alone ([POSIX, command, Rationale](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/command.html)).

**Looking at the hash table.** The same machine, the same shell:

```text
hash
hash -r
```

- `hash` with no arguments prints what bash remembers: for each program it has run, how many times the table was used (hits) and the full path.
- `hash -r` makes bash forget every remembered path. The manual adds that assigning anything to `PATH` clears the table too, so the next use of each name searches again.

`shell-environment-variables` shows the table filling up on a real run. The table belongs to one shell process, so a shell in a new terminal starts with its own, empty table, while the shell you've been using still trusts its old entries.

**What the table buys, and where bash departs from POSIX.** Remembering a path means a command you run often isn't looked up folder by folder each time. That is the lesson's own reading; the two manuals describe the behavior and state no reason. POSIX only permits the shortcut: a shell "may remember" a found location and need not search again until `PATH` is assigned to, but if the remembered location fails, it "shall repeat the search" ([POSIX.1-2024, 2.9.1.4](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html)).

Bash, by default, doesn't re-search: its list of POSIX-mode changes includes re-searching `PATH` when a hashed command no longer exists, and says the same behavior "is also available with shopt -s checkhash" ([Bash manual, Bash POSIX Mode](https://tiswww.case.edu/php/chet/bash/bashref.html)). So a program moved from one folder to another can leave an ordinary bash shell reporting that a file it just ran is missing.

The output is one line per match for `type -a`. Read each line as "this name is a …", and the first line is the one that runs. `shell-environment-docs` shows real output and reads it line by line.

<details class="deeper"><summary>Going deeper: POSIX special builtins, and bypassing a function</summary>

POSIX names a small set of **special builtins**, such as `.`, `export`, `exec`, `set` and `unset`. In its command search, special builtins are found *before* functions. bash follows that only in POSIX mode; normally, a function can shadow any builtin. The manual also notes that, in POSIX mode, an assignment placed before a special builtin stays in effect after it.

To skip a function of the same name, write `command ls`: the `command` builtin runs only builtins or programs found through `PATH`. That is how a function called `ls` can call the real `ls` without calling itself forever.

</details>

```show
title: Asking bash what a name is
text: Step through type -a and command -v in a throwaway PYITE lab container, a Debian 13 host with bash and no aliases set.
simplifies: "A fresh root shell with no aliases or functions defined; only three names are asked about."
scene:
  type: terminal
  host: "root@container: /"
  prompt: "#"
  from: "throwaway docker run --rm pyite/linux:latest bash -c '...', GNU bash on Debian 13"
simulate:
  - caption: "PATH lists six folders. bash searches them left to right for any name that isn't an alias, a function or a builtin."
    run:
      cmd: echo "$PATH"
      out: /usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
      hl: {"/usr/local/sbin": info}
  - caption: "echo is a builtin, and also a program in two folders. The builtin wins, because builtins come before the PATH search."
    run:
      cmd: type -a echo
      out: |
        echo is a shell builtin
        echo is /usr/bin/echo
        echo is /bin/echo
      hl: {"echo is a shell builtin": ok}
  - caption: "ls is only a program. It shows up twice, once for each folder in PATH that holds it, and the first match in PATH order, /usr/bin/ls, is the one that runs."
    run:
      cmd: type -a ls; command -v ls
      out: |
        ls is /usr/bin/ls
        ls is /bin/ls
        /usr/bin/ls
      hl: {"/usr/bin/ls": ok}
  - caption: "cd is a builtin with no program at all: a program couldn't change the shell's own directory. So type answers with one line, and a lookup never reaches PATH."
    run:
      cmd: type -a cd
      out: cd is a shell builtin
      hl: {"cd is a shell builtin": ok}
```

```quiz
question: "You install a newer tool in /usr/local/bin, which comes before /usr/bin in PATH. The old copy in /usr/bin still runs in the terminal you had open. Why?"
choices:
  - text: "bash had remembered the old path in its hash table and no longer searches PATH for that name"
    correct: true
    why: "The manual says bash searches PATH only if the command isn't in the hash table. hash -r, or any assignment to PATH, makes it forget."
  - text: "PATH is read only when you log in"
    why: "PATH is read every time a search happens. Here no search happened, because the hash table answered."
  - text: "Programs in /usr/bin always win over /usr/local/bin"
    why: "The folders are tried in PATH's order. A fresh shell would find the new copy first."
```

## Running it: fork, exec and wait

**The plain idea.** For a program on disk, bash can't just "jump into" it; that would end bash. Instead it makes a copy of itself, and the copy turns into the program. `systemd-primer` explains the three system calls (requests a program makes to the kernel) in detail; here is what they mean for the shell.

1. **fork**: the fork(2) manual page says it creates a new process "by duplicating the calling process". The child gets its own process identifier (PID), and its copies of the parent's open files point at the same files.
2. **exec**: in the child, execve(2) replaces the running program with the new one. It "does not return on success". Open files stay open across it, unless they are marked close-on-exec, a flag that tells the kernel to close them at this point.
3. **wait**: the parent waits. The manual says the exit status is "the value returned by the waitpid system call".

A sticky note is a fair picture of the environment. The copy carries the same notes the parent had, and exec keeps whatever notes it was handed. The picture stops at the return trip: nothing the child writes ever comes back to the parent, except one number, its exit status.

**Why two calls instead of one "run this program".** Ritchie writes that, in "the most common model", creating a process means naming the program it should run, while in Unix the two steps are separate. He offers a candid guess: fork was easy to add.

On the PDP-7, the computer where Unix began, fork "required precisely 27 lines of assembly code", copying the current process to the disk swap area with code that already existed, while a combined fork-exec "would have been considerably more complicated, if only because exec as such did not exist". He adds that the idea wasn't new; the Berkeley time-sharing system, well known to Thompson, also kept the two apart ([Ritchie, 1979](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html)).

**What the split buys.** Ritchie says the new scheme "instantly rendered some very valuable features trivial to implement", naming background jobs with an ampersand and running the shell itself as a command, which is how scripts work. It also leaves a gap between the two calls. In that gap the child is still running bash's code, so it can rewire its own open files before it becomes the program; the next sections show redirections and pipes using exactly that gap.

The cost is that every program starts as a copy of the shell. On Linux, the fork(2) page says fork uses copy-on-write pages, so "the only penalty" is the time and memory to duplicate the parent's page tables and create a task structure for the child.

```mermaid
sequenceDiagram
  participant B as bash
  participant C as child
  participant K as kernel
  B->>K: fork
  K-->>C: copy of bash
  C->>C: redirections
  C->>K: execve /usr/bin/ls
  Note over C: now ls
  C-->>B: exit status
  Note over B: stores it in $?
```

**The words become the program's arguments.** execve takes an array of strings, `argv`, as the new program's command-line arguments. bash fills it with the words left after expansion; the manual says argument 0 "is set to the name given". So `ls ~/logs/*.log` hands `ls` the array `ls`, `/home/alice/logs/app.log`, `/home/alice/logs/web.log`. The program can't tell whether you typed a pattern, two paths or a variable: it only ever sees the finished words.

Globbing is the shell's job, done before the program existed. A consequence you can use: every program gets the same globbing, the same quoting and the same variables for free, because none of it is the program's work. The flip side is that a program can't undo what the shell did; if a star was expanded, the program never learns there was one.

**What the child gets.** The manual lists the separate environment a program runs in. It gets the shell's open files plus the command's redirections, the current folder, the file creation mask (the permissions held back from new files), and the variables and functions marked for export. It cannot change any of these in the shell: the manual says such a command "cannot affect the shell's execution environment".

**Exported variables.** Not every shell variable reaches a program. The environ(7) page describes the environment as an array of `name=value` strings that execve hands to the new program. Only variables marked with `export` go into it. Writing `NAME=value command` puts a variable into that one command's environment and leaves the shell unchanged; `shell-environment-variables` shows the difference on a real script.

**The exit status.** Every command ends with a number from 0 to 255, which bash stores in `$?`. Zero means success; anything else is a kind of failure. The manual reserves some values:

| Status | Meaning |
|---|---|
| 0 | success |
| 1 to 125 | the command's own failure codes; grep(1), for example, returns 1 when no line matched and 2 on an error |
| 126 | the command was found but could not be executed |
| 127 | the command was not found |
| 128 + N | the command was killed by signal number N |

Why 126 and 127 in particular? The POSIX Rationale says historical shells already told "utility not found" apart from "found but cannot execute" in their error messages, but messages change from language to language. Two "seldomly used" numbers let a script make the same distinction without parsing text, and the command, env, nohup and xargs utilities follow the same convention ([POSIX Rationale, C.2.8.2](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)).

The 128 plus N rule is "historical", and the Rationale admits its weakness: a program can itself exit with a number in that range, so the status alone can't always prove a signal. The status is also taken modulo 256, so a C program that calls exit with 256 shows up in the shell as 0, success.

<details class="deeper"><summary>Going deeper: why parent and child share a file position</summary>

The fork(2) page says each file descriptor (the number a program uses for an open file) in the child refers to the same open file description as the parent's, so the two share the file offset, the place where the next read or write happens.

Ritchie explains why. In early Unix the offset lived inside each process. When a command file such as one running ls and then who was started with its output sent to a file, each command's process got a copy of the shell's offset, still 0, so the output of who "overwrites and destroys the output of the preceding ls". The fix was a new system table holding offsets apart from any process ([Ritchie, 1979](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html)). That is why commands in a script, redirected as a group, append to each other instead of overwriting.

</details>

<details class="deeper"><summary>Going deeper: a file that isn't a program</summary>

If execve fails because the file isn't in an executable format, and it isn't a folder, the manual says bash assumes it is a shell script and runs it with a new bash. A script that starts with `#!` is handled by the kernel instead: execve reads the interpreter's path from that first line. The `exec` builtin skips the fork: `exec cmd` replaces the shell itself with `cmd`, so when `cmd` ends, that shell is gone.

The kernel limits how long that first line can be. The execve(2) page says characters beyond the limit are ignored, and the limit is 127 characters before Linux 5.1 and 255 since. The same page records a small piece of history: in UNIX V6 an exec argument list ended with 0 while the list a program received ended with -1, so one couldn't be passed straight on to another exec; since UNIX V7 both end with a null pointer ([execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html)).

</details>

```quiz
question: "A program you start changes its own current folder and sets a new variable, then exits. What changes in your shell?"
choices:
  - text: "Nothing except $?, which now holds the program's exit status"
    correct: true
    why: "The child had copies. Its folder and variables vanish with it; only the exit status comes back through wait."
  - text: "The variable appears in your shell, but the folder stays the same"
    why: "Variables travel only from parent to child, in the environment execve hands over, never back."
  - text: "Both change, because the child shares the shell's memory"
    why: "fork(2) says the two run in separate memory spaces; writes by one don't affect the other."
```

## Subshell or current shell

**The plain idea.** Some commands run inside your shell and can change it; others run in a copy and can't. Knowing which is which explains a whole family of "it did nothing" puzzles. The manual defines a **subshell** as "a copy of the shell process".

The copy is what keeps you safe: whatever a script or a pipeline does to its own folder and variables can't leak into the shell you're typing in. It is also what bites when you *want* a change to stick.

| You write | Where it runs | Can it change your shell? |
|---|---|---|
| `cd /tmp`, `export X=1` | builtins, in the current shell | yes |
| `./script.sh` or `bash script.sh` | a new bash, a child process | no |
| `source script.sh` or `. script.sh` | the current shell reads the file | yes |
| `( cd /tmp; ls )` | a subshell | no: you are back where you were after `)` |
| `$(cmd)` | a subshell | no |
| `a \| b` | each part in its own subshell | no |

**Why `cd` in a script doesn't move your terminal.** The manual's section on shell scripts says that running an executable script is equivalent to running `bash` with the file's name: bash "creates a new instance of itself". The `cd` inside works perfectly, in that new instance. When the script ends, the instance ends, and your terminal's shell was never touched. `bash-primer` shows this with a real script.

**Why `source` does.** The `.` builtin, also spelled `source`, "reads and executes commands from the filename argument in the current shell context". No new process starts, so a `cd`, a variable or a function in the file stays after it ends. That is how your `~/.bashrc` gets its aliases into your shell, as `shell-environment-startup-files` shows. The file doesn't even need to be executable.

The catch is in pipelines. The manual says builtins in a pipeline also run in a subshell, except possibly the last part when the `lastpipe` option is on and job control, the shell's handling of foreground and background jobs, is off. So `echo hi | read x` sets `x` in a copy that ends at once.

**Why the standard won't promise either way.** Shells disagree here, and POSIX chose not to pick a winner. Its Rationale says some shells run the last stage of a pipeline in the current shell, so that piping into read sets the variable, and that this is "allowed, but not required". A portable script "should consider a pipeline to be in a subshell environment, but not depend on it" ([POSIX Rationale, C.2.13](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)).

Bash added its lastpipe option in version 4.2 ([Bash Frequently Asked Questions (FAQ)](https://tiswww.case.edu/php/chet/bash/FAQ)). The FAQ's advice for the common case needs no option: turn the pipeline into a command substitution and assign its output to the variable, so the value is captured in your own shell.

```quiz
question: "A script called goproj does cd /srv/project. You type goproj, and your prompt still shows your home folder. What is the fix that keeps the cd?"
choices:
  - text: "Run it with source goproj, so the current shell reads the commands itself"
    correct: true
    why: "source runs the file in the current shell context, so the cd changes your shell's folder."
  - text: "Make the script executable with chmod +x"
    why: "It already ran. An executable script still runs in a new bash, whose folder ends with it."
  - text: "Add export before the cd"
    why: "export marks variables for children. A child's folder still never travels back to the parent."
```

## Redirections and pipelines

**The plain idea.** A redirection is rewiring done before the program starts. The program just writes to "standard output", file descriptor 1, and never knows that number now points at a file. A **pipe** is a one-way channel inside the kernel; a pipeline connects one program's output to the next one's input, and the programs run *at the same time*.

**What the arrows buy.** The less-than and greater-than signs rewire a program with a character or two on any command line, with no help from the program itself. The idea was inspired by Multics, the large system Bell Labs had worked on before ([Ritchie, 1979](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html)).

**Redirections are set up before exec.** The manual says the separate environment holds "the shell's open files, plus any modifications and additions specified by redirections to the command". The child opens and connects them, then calls execve, and execve(2) keeps them open. They are processed left to right, which is why order matters.

The manual's own example: `ls > dirlist 2>&1` sends both output and errors to `dirlist`, while `ls 2>&1 > dirlist` sends only the output there, because standard error was copied from standard output *before* it moved. `shell-text-streams` takes this apart.

**A trap that follows from this.** The manual says `>` creates the file if it doesn't exist, and "if it does exist it is truncated to zero size". The truncation happens when the redirection is set up, before the program runs. So `sort names.txt > names.txt` empties `names.txt` first, and `sort` then reads an empty file. Write to a new file, and rename it afterwards.

Shells offer a guard rail for this. With the noclobber option on, which you set with set -C, the bash manual says a plain greater-than redirection "fails if the file ... exists and is a regular file". A greater-than followed by a bar, a form POSIX adopted from the Korn shell, overrides it for one command. The POSIX Rationale calls the pair "a safety feature to prevent inadvertent overwriting of existing files" ([POSIX Rationale, C.2.7](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)). With it on, the sort line above fails with an error and names.txt survives. It only protects a shell where someone has turned it on, so a script shouldn't count on it.

**Pipes are connected first.** The manual says the pipe connection "is performed before any redirections specified by" the command, so a redirection on a pipeline's command overrides its pipe. Each command in a multi-command pipeline "is executed in its own subshell, which is a separate process". The shell waits for all of them to finish.



**What pipes bought.** Ritchie calls the genius of the pipeline that it is built "from the very same commands used constantly in simplex fashion", and says the term "filter" was soon coined. Commands had to change for it: no one had imagined sort or pr reading standard input when given no file. The result is that a pipeline needs no programs written specially for it ([Ritchie, 1979](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html)).

<details class="deeper"><summary>Going deeper: how a pipe paces the programs on each side</summary>

The pipe(7) page describes the rules that let programs run side by side. A pipe has a limited capacity; when it is full, a write blocks (or fails, for a non-blocking writer), so a fast producer waits for a slow consumer. Since Linux 2.6.11 the default capacity is 16 pages, 65,536 bytes with 4,096-byte pages, and the page warns applications not to rely on any particular size.

When every writer has closed its end, the reader sees end-of-file; when every reader has closed its end, a write raises the SIGPIPE signal ([pipe(7)](https://man7.org/linux/man-pages/man7/pipe.7.html)). The signal(7) page lists SIGPIPE's default action as terminating the process, which is how a pipeline ending in head can stop the commands before it early: once head exits, their next write ends them ([signal(7)](https://man7.org/linux/man-pages/man7/signal.7.html)).

</details>

```show
title: "The processes behind grep error app.log | sort | uniq -c"
text: "One child per command, all started together, all children of your shell. In this example, app.log has no line containing error."
simplifies: "Worked from the bash manual and fork(2), not a recorded run; no PIDs shown. What sits between process 1 and your shell depends on how you logged in. sort and uniq are assumed to succeed."
scene:
  type: tree
  layout: outline
  from: "bash manual 5.3, 3.2.3 Pipelines and 3.7.3; fork(2); grep(1) EXIT STATUS"
  nodes:
    - {id: p1, label: "process 1 (systemd)"}
    - {id: login, parent: p1, label: "login chain (varies)"}
    - {id: bash, parent: login, label: "bash, your shell"}
    - {id: g, parent: bash, label: "grep error app.log", hidden: true}
    - {id: s, parent: bash, label: "sort", hidden: true}
    - {id: u, parent: bash, label: "uniq -c", hidden: true}
simulate:
  - caption: "bash reads the line and finds two | operators, so the pipeline has three commands. Your shell is a descendant of process 1, like every process."
    mark: {bash: {text: reading the line, tone: info}}
  - caption: "bash makes two pipes and forks three children, one per command. Each starts as a copy of bash, with its own PID and bash as its parent."
    add: [g, s, u]
    mark: {bash: {text: parent of 3, tone: info}, g: copy of bash, s: copy of bash, u: copy of bash}
  - caption: "Each child connects its pipe ends first, then its own redirections, then calls execve. grep writes into pipe 1, sort reads pipe 1 and writes pipe 2, and uniq reads pipe 2 and writes to the terminal."
    mark: {g: {text: "stdout → pipe 1", tone: info}, s: {text: "pipe 1 → pipe 2", tone: info}, u: {text: "pipe 2 → terminal", tone: info}}
  - caption: "All three run at the same time. bash doesn't wait for grep before starting sort; it waits for all three to end."
    mark: {bash: {text: waiting for all 3, tone: muted}}
  - caption: "grep finds no line with error and exits with status 1, as grep(1) documents. sort sees the end of its input and ends; so does uniq."
    mark: {g: {text: exit 1, tone: bad}, s: {text: exit 0, tone: ok}, u: {text: exit 0, tone: ok}}
  - caption: "The children are gone. The pipeline's status is uniq's, the last command: $? is 0, and grep's failure is hidden. With set -o pipefail, $? would be 1, grep's."
    del: [g, s, u]
    mark: {bash: {text: "$? 0, pipefail: 1", tone: warn}}
```

**pipefail.** By default, the manual says, a pipeline's status is the status of its last command. With the `pipefail` option on, it is "the value of the last (rightmost) command to exit with a non-zero status, or zero if all commands" succeed. It is off by default. You turn it on with:

```text
set -o pipefail
```

- `set` changes shell options in the current shell.
- `-o pipefail` turns on the option by its name; `set +o pipefail` turns it off again.

There is no output. Scripts in `bash-scripts-expansions` and `bash-scripts-functions-errors` start with `set -euo pipefail`, so a failure early in a pipe isn't lost.

**Why the last command decides, by default.** The POSIX Rationale records that someone suggested returning a failure if any command in a pipeline failed. It was turned down because "the choice of the last-specified command semantics are historical practice and would cause applications to break if changed" ([POSIX Rationale, C.2.9.2](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)).

The fix came as an option instead. Bash added pipefail in version 3.0 ([Bash FAQ](https://tiswww.case.edu/php/chet/bash/FAQ)), and the 2024 edition of POSIX added it to the standard set command, so a plain sh script may now use it on a shell that follows that edition ([POSIX.1-2024, 2.9.2 and set](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html)). The trade-off of turning it on: a command that fails harmlessly, such as a grep that finds nothing, now fails the whole pipeline too.

```quiz
question: "A backup line reads tar -c /srv | gzip > backup.tgz. tar fails, gzip succeeds. Without pipefail, what does $? say?"
choices:
  - text: "0, because the pipeline's status is gzip's, the last command"
    correct: true
    why: "That is the default rule, and why scripts set -o pipefail: then the status would be tar's non-zero one."
  - text: "tar's non-zero status, because the first failure wins"
    why: "That is close to what pipefail gives (the rightmost failure), but pipefail is off by default."
  - text: "Nothing, because gzip ran before tar"
    why: "They run at the same time, connected by the pipe; bash waits for both."
```

## What goes wrong and how you'd see it

Each failure below has one step to blame, and one way to look at that step. Read them as a map back to the sections above: the symptom tells you the station, and the station tells you the fix.

- **Command not found.** The name isn't an alias, function or builtin, and no `PATH` folder holds an executable file of that name. bash prints an error and `$?` is 127. Look at `echo "$PATH"` and `type -a name`. A common cause is a program installed in a folder that isn't on `PATH`; another is a script in the current folder typed without `./`, since bash searches only the folders `PATH` lists.
- **Found but not runnable.** The file exists but lacks execute permission, or its `#!` line names an interpreter that isn't there. The status is 126 for "not executable"; `shell-troubleshooting` takes the `#!` case apart.
- **The old program still runs.** bash's hash table points at a path you've changed. `type name` says it is hashed. `hash -r` clears the table; the `checkhash` option, off by default, makes bash check the remembered file exists before running it.
- **A glob matched nothing.** The program complains about a file whose name contains a `*`. That is the pattern, passed through unchanged. Check what the line becomes with `echo` in front, as `shell-files-expansion` does.
- **A file name split at a space.** `rm $f`, where `f` holds `my report.txt`, removes `my` and `report.txt`, or fails on both. The unquoted result of `$f` was split at station 3. Run the line after `set -x`, and bash prints the words it really passed; the fix is `"$f"`.
- **An alias hides a program.** A command behaves differently in your terminal than in a script. Aliases aren't expanded in non-interactive shells, and scripts are non-interactive, unless `expand_aliases` is set. `type -a name` lists the alias first; `\name` or `command name` runs the program itself.
- **A `cd` or variable that didn't stick.** It ran in a child or a subshell: a script, `( )`, `$( )` or a pipeline. Use `source`, or move the command out of the pipe.
- **A pipeline that "worked" but didn't.** An early command failed, and the last one succeeded. Turn on `pipefail`, or read each stage's status from the `PIPESTATUS` array, which the bash manual describes as "containing a list of exit status values from the commands in the most-recently-executed foreground pipeline".
- **A file emptied by its own redirection.** A command that reads a file and writes back to it with a greater-than sign leaves the file empty, because the shell truncated it before the program started. Write to a new name and rename it; set -C turns the mistake into an error instead.
- **A status that lies about a signal or a large number.** A program that exits with 256 reports 0, and a program's own status of, say, 130 looks like signal 2. When the number matters, read the program's documentation for its codes rather than decoding the 128 plus N rule blindly.

## Background

**The group that began Unix.** Dennis Ritchie was part of the small group (with K. Thompson, M. D. McIlroy and J. F. Ossanna) that began Unix at Bell Laboratories ([Ritchie, 1979](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html)).

**Where bash comes from.** The bash manual says the name stands for "Bourne-Again SHell", a pun on Stephen Bourne, who wrote the direct ancestor of today's sh in the Seventh Edition of Bell Labs Research Unix ([Bash manual, What is Bash?](https://tiswww.case.edu/php/chet/bash/bashref.html)). The Bash Frequently Asked Questions (FAQ) list says Brian Fox of the Free Software Foundation wrote it, and that Chet Ramey of Case Western Reserve University develops and maintains it ([Bash FAQ](https://tiswww.case.edu/php/chet/bash/FAQ)).

**Where the arrows came from.** Ritchie writes that the less-than and greater-than notation "was not present from the very beginning" of PDP-7 Unix but "did appear quite early", inspired by Multics, the large system Bell Labs had worked on before. On Multics, sending a listing to a file took one command to attach the output stream to the file, the listing command, and another to attach output back to the terminal.

Nobody thought to build that into the Multics shell, which he speculates was because the input/output (I/O) system was written at Bell Labs and the shell at the Massachusetts Institute of Technology (MIT). On Unix, Thompson controlled both, so "it was a matter of an hour or so to implement it" ([Ritchie, 1979](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html)). What it bought was rewiring with a character or two on any command line, with no help from the program.

**Who asked for pipes.** Ritchie writes that pipes "appeared in Unix in 1972", at the suggestion, "or perhaps insistence", of M. D. McIlroy. Years earlier McIlroy had proposed treating commands as operators whose left and right sides named the input and output, explained one afternoon on a blackboard. It "failed to ignite any immediate action": the notation seemed too radical, and nobody could see how to tell a command's options from its files.

When pipes were finally added, the first notation reused the greater-than sign, so a sort fed into pr and then opr was written as a chain of greater-than signs, and an option such as pr's -2 needed quotes because blanks ended each part. That notation "survived only a couple of months" before the single bar replaced it ([Ritchie, 1979](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html)).

## Summary

- bash works through fixed steps: read a line, cut it into words and operators, expand the words, set up redirections, run the command, and collect its exit status.
- Expansions run in order: braces, then tilde, variables, arithmetic and command substitution, then word splitting, then filename expansion, then quote removal.
- Word splitting touches only unquoted expansion results. Double quotes stop splitting and globbing but still let variables through, so "$f" is the safe form.
- For a name without a slash, bash tries an alias, a function, a builtin, the hash table and then a `PATH` search. A name that contains a slash skips that search.
- A program runs in a child made by fork and replaced by exec. The child gets copies of the environment, the folder and the open files, and only the exit status comes back.
- Scripts, parentheses, command substitutions and pipelines run in a copy of the shell. The source command runs a file in the current shell, so its changes stay.
- Redirections are set up before the program starts, from left to right, so writing to the file a command reads from empties it first.
- A pipeline reports the status of its last command, unless pipefail is on.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Metacharacter | A character that ends a word when it isn't quoted | Concepts for this lesson |
| Expansion | A rewrite of a word before the command runs | The expansion order |
| Word splitting | Cutting unquoted expansion results at the characters in `IFS` | The expansion order |
| Globbing | Replacing an unquoted pattern with the sorted file names that match, also called filename expansion | The expansion order |
| Alias | A name that bash replaces with its own text while reading the line | Reading the line: words, operators and quotes |
| Builtin | A command inside bash, which runs without starting another program | Finding the command |
| Hash table | bash's memory of the full path where it last found each program | Finding the command |
| fork and exec | The two calls that start a program: copy the current process, then replace the copy with the program | Running it: fork, exec and wait |
| Environment | The name=value strings handed to a new program; only exported variables are in it | Running it: fork, exec and wait |
| Exit status | The number from 0 to 255 a command hands back; 0 means success | Running it: fork, exec and wait |
| Subshell | A copy of the shell process | Subshell or current shell |
| pipefail | An option that makes a pipeline fail when any of its commands fails | Redirections and pipelines |

## Check your understanding

1. You type `echo '$HOME'`, `echo "$HOME"` and `echo $HOME`. Which station of the expansion order decides how each one differs, and when would the last two give different results?

   <details class="deeper"><summary>Answer</summary>

   Single quotes switch off all expansion, so the first prints the five characters. The other two both expand `$HOME` at station 2. They differ only at stations 3 and 4: unquoted, the value is split at spaces and checked for glob characters. If `HOME` held a space or a `*`, the unquoted version would pass different words.

   </details>

2. On a machine you don't know, `ls` prints its listing differently in your terminal than inside a script. How would you find out why?

   <details class="deeper"><summary>Answer</summary>

   Run `type -a ls` in the terminal. If the first line says it is an alias, the alias's text holds the extra options, and scripts don't expand aliases. Confirm by running `\ls`, which skips the alias, then look for where the alias is defined in the startup files (`shell-environment-startup-files`).

   </details>

3. A script sets `LOGDIR=/var/log/app` without `export` and then runs a program that reads `LOGDIR`. The program sees nothing. Explain why, using what execve hands the program.

   <details class="deeper"><summary>Answer</summary>

   execve hands the new program only the environment array, and bash puts into it only variables marked for export. `LOGDIR` is a shell variable. `export LOGDIR`, or `LOGDIR=/var/log/app program`, puts it in the program's environment.

   </details>

4. Why can't `cd` be fixed by writing a better `cd` program, and which other commands share that reason?

   <details class="deeper"><summary>Answer</summary>

   A program runs in a child, and a child's folder change stays in the child. Anything that must change the shell itself has to run inside it: `cd`, `export`, `source`, `alias`, `set`, `exit`.

   </details>

5. A pipeline `cmd1 | cmd2 > out.txt` writes nothing to `out.txt`, and `$?` is 0. What are the two things you'd check first, and in what order?

   <details class="deeper"><summary>Answer</summary>

   First, `cmd1`'s status, which the default hides: `echo "${PIPESTATUS[@]}"` right after, or rerun with `set -o pipefail`. Then whether `cmd1` wrote to standard error instead of standard output, which the pipe doesn't carry unless you add `2>&1` before the `|`, or use `|&`.

   </details>

6. When Unix first gained fork, the chdir command stopped working. Explain what went wrong, using what you know about parents, children and the current folder.

   <details class="deeper"><summary>Answer</summary>

   Before fork, chdir was an ordinary command that changed the folder of the one process attached to the terminal. After fork, the shell ran it in a child, which changed its own folder and exited, leaving the shell untouched. The fix was to run chdir inside the shell, which is why cd is a builtin today.

   </details>

7. Why didn't POSIX make a pipeline fail whenever any of its commands fails, and what did shells do instead?

   <details class="deeper"><summary>Answer</summary>

   The last-command rule was historical practice, and the standard's authors judged that changing it would break existing applications. Shells added an opt-in option, pipefail, which bash has had since version 3.0 and POSIX added in its 2024 edition.

   </details>

## Where you'll see this

Each lab below lets you watch one station of this lesson on a real shell; the list says which.

- `shell-primer`: the steps in brief, and one `grep` line through every station.
- `shell-first-steps-commands`: your first commands, `$?` after a failure, and Ctrl-C stopping a child.
- `shell-first-steps-files-and-pipes`: pipes and redirection on real files.
- `shell-files-expansion`: globs, braces and quoting, with `echo` and `set -x` to see the words.
- `shell-text-streams`: file descriptors, the order of redirections, and here-documents.
- `shell-environment-docs`: `type`, builtins against programs, and `help`.
- `shell-environment-variables`: exported variables, `PATH` order and the hash table, measured.
- `shell-environment-startup-files`: where aliases and functions come from, and `source`.
- `shell-troubleshooting`: broken `PATH`, bad `#!` lines and the error each one prints.
- `bash-primer`: a script as a new process, `source` in the current shell, and exit codes.
- `bash-scripts-functions-errors`: strict error handling with `set -euo pipefail` in a script.
- `systemd-primer`: fork, exec and wait from the kernel's side, and process 1 at the top of the tree.

## Reference

- [GNU Bash Reference Manual 5.3, Shell Operation](https://www.gnu.org/software/bash/manual/html_node/Shell-Operation.html): the seven steps from reading a line to collecting the exit status, alias expansion while tokenizing (The big picture, Reading the line)
- [Bash manual, Definitions](https://www.gnu.org/software/bash/manual/html_node/Definitions.html): token, word, operator, metacharacter, builtin, exit status (Concepts, Reading the line)
- [Bash manual, Quoting](https://www.gnu.org/software/bash/manual/html_node/Quoting.html): backslash, single, double and dollar-single quotes, what double quotes keep special (Reading the line)
- [Bash manual, Aliases](https://www.gnu.org/software/bash/manual/html_node/Aliases.html): unquoted first word, `ls` aliased to `ls -F`, no second expansion, next-line rule, not expanded in non-interactive shells (Reading the line, Finding the command, What goes wrong)
- [Bash manual, Shell Expansions](https://www.gnu.org/software/bash/manual/html_node/Shell-Expansions.html) with its subsections on tilde expansion, command substitution, word splitting, filename expansion and quote removal: the order, which expansions add words, tilde results treated as quoted, trailing newlines removed, `nullglob` and `failglob` (The expansion order)
- [Bash manual, Command Search and Execution](https://www.gnu.org/software/bash/manual/html_node/Command-Search-and-Execution.html): function, builtin, hash table, `PATH`, slash in the name, `command_not_found_handle`, status 127 (Finding the command, What goes wrong)
- [Bash manual, Shell Builtin Commands](https://www.gnu.org/software/bash/manual/html_node/Shell-Builtin-Commands.html), [Bourne Shell Builtins](https://www.gnu.org/software/bash/manual/html_node/Bourne-Shell-Builtins.html) and [Bash Builtins](https://www.gnu.org/software/bash/manual/html_node/Bash-Builtins.html): why builtins exist, `.`/`source`, `exec`, `export`, `hash`, `command`, `type` (Finding the command, Running it, Subshell or current shell)
- [Bash manual, Special Builtins](https://www.gnu.org/software/bash/manual/html_node/Special-Builtins.html): special builtins before functions in POSIX mode (Finding the command)
- [Bash manual, Command Execution Environment](https://www.gnu.org/software/bash/manual/html_node/Command-Execution-Environment.html) and [Environment](https://www.gnu.org/software/bash/manual/html_node/Environment.html): what a child inherits, subshells, builtins in pipelines, exported variables, `NAME=value command` (Running it, Subshell or current shell)
- [Bash manual, Exit Status](https://www.gnu.org/software/bash/manual/html_node/Exit-Status.html): 0 to 255, 126, 127, 128+N, `$?`, `waitpid` (Running it)
- [Bash manual, Shell Scripts](https://www.gnu.org/software/bash/manual/html_node/Shell-Scripts.html): an executable script runs in a new instance of bash, the `#!` line (Running it, Subshell or current shell)
- [Bash manual, Redirections](https://www.gnu.org/software/bash/manual/html_node/Redirections.html) and [Pipelines](https://www.gnu.org/software/bash/manual/html_node/Pipelines.html): left-to-right order, `ls > dirlist 2>&1`, pipe connected before redirections, each command in its own subshell, the pipeline's status, `pipefail` (Redirections and pipelines)
- [Bash manual, The Set Builtin](https://www.gnu.org/software/bash/manual/html_node/The-Set-Builtin.html), [The Shopt Builtin](https://www.gnu.org/software/bash/manual/html_node/The-Shopt-Builtin.html) and [Bash Variables](https://www.gnu.org/software/bash/manual/html_node/Bash-Variables.html): `-o pipefail` off by default, `checkhash`, `lastpipe`, `nullglob`, `failglob`, `PIPESTATUS` (Redirections and pipelines, What goes wrong)
- [fork(2)](https://man7.org/linux/man-pages/man2/fork.2.html), Linux man-pages 6.20: duplicating the calling process, separate memory spaces, inherited file descriptors, return values (Running it, Redirections and pipelines); also copy-on-write and its cost, shared file offsets
- [execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html): replaces the program, does not return on success, `argv` and `envp`, file descriptors kept unless close-on-exec, interpreter scripts (Running it, Redirections and pipelines); also the #! line length limit and the UNIX V6 and V7 argument-list history
- [environ(7)](https://man7.org/linux/man-pages/man7/environ.7.html): the environment array, `name=value`, inherited on fork, `NAME=value command`, `PATH` searched beginning to end (Running it)
- [chdir(2)](https://man7.org/linux/man-pages/man2/chdir.2.html): changes the calling process's folder; a child inherits its parent's (Finding the command)
- [grep(1)](https://man7.org/linux/man-pages/man1/grep.1.html): exit status 0, 1 and 2 (Running it, Redirections and pipelines)
- [POSIX.1-2024, Shell Command Language](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html), sections 2.6 Word Expansions, 2.9.1.4 Command Search and Execution and 2.13 Shell Execution Environment: no brace expansion, special built-ins first, remembered locations, pipeline commands in subshells (The expansion order, Finding the command); also a remembered location that fails must be searched again, and the pipefail option added to set and to 2.9.2
- [Dennis M. Ritchie, The Evolution of the Unix Time-sharing System](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html), Language Design and Programming Methodology conference, Sydney, September 1979 (reprinted in AT&T Bell Laboratories Technical Journal, October 1984): the shell's read, fork, exec and wait loop, the shell as a user program, the PDP-7 shell before fork, why fork and exec are separate, chdir breaking after fork, shared file offsets, the origin of redirection in Multics, McIlroy and pipes in 1972, the first pipe notation (The big picture, Finding the command, Running it, Redirections and pipelines, Background)
- [Bash Reference Manual 5.3, single-page copy on Chet Ramey's site](https://tiswww.case.edu/php/chet/bash/bashref.html): What is Bash? (the name, Stephen Bourne, the Seventh Edition, POSIX conformance), Major Differences From The Bourne Shell (backquotes kept for backwards compatibility, pipefail), Bash POSIX Mode (re-searching a vanished hashed command, checkhash), Aliases (functions preferable, no arguments in an alias), noclobber and the greater-than-bar operator (The big picture, Background, The expansion order, Finding the command, Redirections and pipelines)
- [Bash FAQ, version 4.16](https://tiswww.case.edu/php/chet/bash/FAQ): Brian Fox and Chet Ramey, pipefail new in bash 3.0, lastpipe new in bash 4.2, why piping into read doesn't set the variable (Background, Subshell or current shell, Redirections and pipelines)
- [POSIX.1-2024 Rationale, Shell Command Language (Shell and Utilities volume, Appendix C.2)](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html): single quotes and dollar-single quotes (C.2.2), why aliases exist (C.2.3.1), brace and tilde ordering, splitting only expansion results, backquotes, arithmetic syntax and awk-style splitting (C.2.6), noclobber and redirection order (C.2.7), 126, 127, 128 plus N and modulo 256 (C.2.8.2), the command search order (C.2.9.1), last-command pipeline status (C.2.9.2), pipelines and subshells (C.2.13) (Reading the line, The expansion order, Finding the command, Running it, Subshell or current shell, Redirections and pipelines)
- [POSIX.1-2024, command utility, Rationale](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/command.html): command -v and -V replacing type, whence and which (Finding the command)
- [pipe(7)](https://man7.org/linux/man-pages/man7/pipe.7.html): pipe capacity and its history, blocking when full, end-of-file and SIGPIPE (Redirections and pipelines)
- [signal(7)](https://man7.org/linux/man-pages/man7/signal.7.html): SIGPIPE's default action terminates the process (Redirections and pipelines)
- [umask(2)](https://man7.org/linux/man-pages/man2/umask.2.html): the file mode creation mask turns permissions off for newly created files (Running it)
- [open(2)](https://man7.org/linux/man-pages/man2/open.2.html): the close-on-exec flag of a file descriptor (Running it)
