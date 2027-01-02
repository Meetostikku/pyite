# Streams: file descriptors, redirection and xargs

## Introduction

**What it is, and the problem.** Every running program has numbered doors for its text: one for input, one for normal output and one for errors. When you only ever look at a screen, the doors blur together: progress messages and errors arrive mixed, a log you keep is a log you can't watch, and a list of names in a file is not yet a command. This lab takes a program's outputs apart and sends each one where it belongs, with redirection, `/dev/null` and `tee`. It also writes input straight into a command with a here-document, and turns lines of input into arguments with `xargs`.

**Where it came from.** The module's primer, `shell-primer`, and `shell-first-steps-files-and-pipes` tell where redirection and pipes came from. This lab's Going deeper folds add who built some of the pieces underneath, such as here-documents, descriptor files and `xargs`, mostly from Doug McIlroy's history of the early Unix manuals ([McIlroy, 1987](https://mcilroy.cs.dartmouth.edu/reader.pdf)).

**Where this lab fits.** This is lab 1 of four in the series `shell-text`. It looks underneath the `>`, `>>`, `2>` and `|` of `shell-first-steps-files-and-pipes`. The next labs, `shell-text-regex`, `shell-text-filters` and `shell-text-editing`, search, reshape and edit the text that these doors carry.

## Before you start

- `shell-first-steps-files-and-pipes`: `>`, `>>`, `2>`, pipes, `cat`, `wc`.
- `shell-files-tree`: absolute paths and `ls -l`, including the `l` type of a symbolic link.

This is lab 1 of a series of four.

Open a terminal on `srv1` from the topology; you are `root`. Everything in this lab happens on `srv1`.

## Scenario

The office server `srv1` runs a job called `nightly` that writes the night's reports. It causes three
small problems:

1. Its output is a muddle: progress messages and errors arrive together on the screen.
2. Its log has to be kept, but you also want to watch what it says.
3. A ticket asks you to compress three old logs, listed in a file.

In this lab you take a program's outputs apart and send each one where it belongs. You also write a
small script without an editor, and turn a list of names into a command.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

> **What's real here.** `srv1` is a lab container that shares the PYITE virtual machine's Linux
> kernel, so file descriptors, redirections, pipes and `/proc` are all real. `nightly` is a stand-in:
> a short script the lab installed as `/usr/local/bin/nightly`. It writes no reports and talks to
> no mail server; it just prints the same three progress lines and two problem lines every time you
> run it, so you can predict exactly what goes where. The logs in `/srv/archive` are small one-line
> files the lab made for the compression task.

## Concepts for this lab

### Three numbered doors

Lab `shell-first-steps-files-and-pipes` showed you `>`, `>>`, `2>` and `|`. This lab looks underneath
them.

Every running program is a **process**. The kernel keeps a small table of the files each process has
open. Each entry in that table has a number, its **file descriptor**. A program never writes "to the
screen" or "to a file". It writes to a number, and the kernel looks up where that number leads.

Three numbers are already open before a program's first line runs. Every Unix program follows this
convention:

| Number | Name | The program uses it for | Normally leads to |
|---|---|---|---|
| 0 | standard input (stdin) | reading its input | your terminal (the keyboard) |
| 1 | standard output (stdout) | its results | your terminal |
| 2 | standard error (stderr) | complaints and progress meant for a person | your terminal |

Think of them as three numbered doors in the program's room. The program only knows the door numbers.
The shell builds the room before the program moves in, and it decides what is behind each door.

The convention is written down, not just a habit. The Linux manual page for the standard streams
says that under normal circumstances every program starts with three streams open: one for input,
one for output and one "for printing diagnostic or error messages". It adds that the C standard
(C11) and the Portable Operating System Interface (POSIX) standard, POSIX.1-2008, require all three
to be open at program startup ([stdin(3)](https://man7.org/linux/man-pages/man3/stdin.3.html)). A
program can therefore write to door 2 without first checking whether it exists.

### Why there is a separate door for errors

Door 2 was not there at the start. In the early editions of Unix, "all programs placed diagnostics
on the standard output" (a diagnostic is a program's message about a problem). That caused trouble
when the output went into a file, and it "became intolerable" once pipes could send it into another
program that didn't expect it. So a separate door for errors was added
([McIlroy, 1987](https://mcilroy.cs.dartmouth.edu/reader.pdf)).

A second door was not quite enough. With several programs running in one pipeline, an error could
come from any of them, so diagnostics "needed to identify themselves" (McIlroy, 1987). The lesson's
own reading is that this is why every line the nightly job prints starts with its own name: when its
errors land on your screen among another program's, you can still tell whose they are.

The trade-off is that one program now has two outputs, and you have to decide where each goes. That
is what the rest of this lab is about.

### What a redirection does

When you type a command, bash starts a new process, sets up its file descriptors, and only then runs
the program in it. A **redirection** is an instruction for that set-up step:

| You write | The shell does, before the program starts |
|---|---|
| `> file` (short for `1> file`) | opens `file`, emptying it, and puts it behind door 1 |
| `>> file` | opens `file` for adding at the end, behind door 1 |
| `2> file` | the same for door 2 |
| `< file` | opens `file` for reading behind door 0 |
| `2>&1` | makes door 2 lead wherever door 1 leads **right now** |
| `cmd1 \| cmd2` | makes a pipe: door 1 of `cmd1` is its writing end, door 0 of `cmd2` its reading end |

The bash manual says redirections "are processed in the order they appear, from left to right". That
one sentence explains Part 1.

Why the shell, and not each program? Because the doors are set up in the gap between making a new
process and loading the program into it. The shell first copies itself (fork), arranges the copy's
doors, and only then replaces the copy with the program (exec). The program inherits the doors and
never needs code for opening files by name.

The cost is that a program can't see its redirections at all. It only sees where each door leads.

### Why programs fit together

The same design makes pipes simple: a program that reads door 0 and writes door 1 can stand anywhere
in a chain. A 1978 foreword by Doug McIlroy, of the group at Bell Labs that built Unix, and two
colleagues put the rule this way: "Expect the output of every program to become the input to
another, as yet unknown, program"
([Wikipedia, Unix philosophy](https://en.wikipedia.org/wiki/Unix_philosophy)).

<details class="deeper"><summary>Going deeper: naming a door as a file, and other redirection rules</summary>

Some programs only accept a file name, not a door; the end of this fold tells the two old answers.
Bash knows the names /dev/stdin,
/dev/stdout, /dev/stderr and /dev/fd/N, and emulates them if the system doesn't provide them
([bash(1)](https://manpages.debian.org/trixie/bash/bash.1.en.html)).

Three more rules from the same manual page explain errors you may meet. The word after a
redirection is expanded first, and if it turns into more than one word, bash reports an error instead
of guessing. With the noclobber option set, a single greater-than refuses to overwrite an existing
regular file; a greater-than followed by a vertical bar overrides that. And descriptors above 9
"should be used with care", because they may clash with ones the shell uses internally.

**The dash and descriptor files.** Some programs only accept a file name, not a door. Thompson's
early answer, in the Fifth Edition's sort command, was a special name, a single dash, meaning
standard input. McIlroy notes the dash "caught on" but stayed a property of each program, not of the
system. Ritchie, at Rob Pike's suggestion, later added special files that stand for already open
descriptors, in the Eighth Edition ([McIlroy, 1987](https://mcilroy.cs.dartmouth.edu/reader.pdf)).

</details>

## Part 1 — File descriptors and the order of redirections

### The idea

`nightly` writes three progress lines to stdout and two problems to stderr. On screen they look like
one stream, but they leave the program through two different doors. To keep everything it said in one
file, you have to send both doors there. The order you write that in decides whether it works.

### See it

The kernel shows every process's table of doors under `/proc`. Each process has a number, its
process identifier (PID). The folder `/proc/<PID>/fd` holds one symbolic link per open file
descriptor, named by its number. `/proc/self` always means "the process reading it", so `ls` can
show its own doors (proc(5)):

```bash on:srv1
ls -l /proc/self/fd
```

```text
total 0
lrwx------ 1 root root 64 Dec 15 16:23 0 -> /dev/pts/1
lrwx------ 1 root root 64 Dec 15 16:23 1 -> /dev/pts/1
lrwx------ 1 root root 64 Dec 15 16:23 2 -> /dev/pts/1
lr-x------ 1 root root 64 Dec 15 16:23 3 -> /proc/128/fd
```

Each line is one door. Only two parts of a line matter here: the name just before `->` is the door
number, and the path after `->` is where that door leads. (The `l` at the start says the entry is a
symbolic link.)

`/dev/pts/1` is your terminal; yours may have another number. Doors 0, 1 and 2 all lead to it. Door 3
is `ls` itself, reading the directory it was asked to list; 128 was its PID.

Now let the shell redirect, and look again. The first line uses the order `> file 2>&1`, the third
the order `2>&1 > file`:

```bash on:srv1
ls -l /proc/self/fd > /tmp/fds.txt 2>&1
cat /tmp/fds.txt
ls -l /proc/self/fd 2>&1 > /tmp/fds2.txt
cat /tmp/fds2.txt
```

```text
l-wx------ 1 root root 64 Dec 15 16:23 1 -> /tmp/fds.txt
l-wx------ 1 root root 64 Dec 15 16:23 2 -> /tmp/fds.txt

l-wx------ 1 root root 64 Dec 15 16:23 1 -> /tmp/fds2.txt
lrwx------ 1 root root 64 Dec 15 16:23 2 -> /dev/pts/1
```

(Only the lines for doors 1 and 2 are shown.) With `> file 2>&1`, both doors led to the file. The
same two redirections in the other order left door 2 on the terminal.

```show
title: "The shell sets up the doors from left to right"
text: "Step through the two orders of the same redirections, with ls -l /proc/self/fd showing its own doors."
simplifies: "Door 3, ls reading /proc/self/fd, is left out; nightly gets its doors in exactly the same way."
scene:
  type: table
  from: "shell-text-streams, ls -l /proc/self/fd on pyite/linux (README output)"
tables:
  "> /tmp/fds.txt 2>&1":
    columns: ["door (fd)", what it is, leads to]
    rows: [["0", "input (stdin)", /dev/pts/1], ["1", "output (stdout)", /dev/pts/1], ["2", "errors (stderr)", /dev/pts/1]]
  "2>&1 > /tmp/fds2.txt":
    columns: ["door (fd)", what it is, leads to]
    rows: [["0", "input (stdin)", /dev/pts/1], ["1", "output (stdout)", /dev/pts/1], ["2", "errors (stderr)", /dev/pts/1]]
simulate:
  - caption: "Before any redirection, a new process gets the shell's three doors (file descriptors): input, output and errors. ls -l /proc/self/fd shows all three leading to the terminal, /dev/pts/1."
  - caption: "Right order. > /tmp/fds.txt comes first: the shell opens the file, empties it and puts it behind door 1."
    tables: {"> /tmp/fds.txt 2>&1": {set: [["1", "output (stdout)", /tmp/fds.txt]]}}
  - caption: "2>&1 comes next: the error door is made to lead where the output door leads now, the file. ls reported 1 -> /tmp/fds.txt and 2 -> /tmp/fds.txt."
    tables: {"> /tmp/fds.txt 2>&1": {set: [["2", "errors (stderr)", /tmp/fds.txt]]}}
    mark: {"> /tmp/fds.txt 2>&1": {"1": ok, "2": ok}}
  - caption: "Wrong order. 2>&1 comes first, while door 1 still leads to the terminal, so the error door copies the terminal."
    mark: {"2>&1 > /tmp/fds2.txt": {"2": warn}}
  - caption: "Then > /tmp/fds2.txt moves only the output door, 1. ls reported 1 -> /tmp/fds2.txt and 2 -> /dev/pts/1. With nightly, this order left the warning and the error on screen."
    tables: {"2>&1 > /tmp/fds2.txt": {set: [["1", "output (stdout)", /tmp/fds2.txt]]}}
    mark: {"2>&1 > /tmp/fds2.txt": {"1": ok, "2": bad}}
```

In the card, each table is one run: the rows are the doors, and each step is one redirection,
applied in the order it is written.

**Predict.** Run `nightly` with no redirection, then `nightly 2>&1 > /root/answers/nightly.out`. What appears on the screen the second time, and what is in the file?

**Task 1.** Capture everything `nightly` writes, errors included and in the order it wrote them, in `/root/answers/nightly.out`. Try the wrong order first, look, then the right one:

```bash on:srv1
nightly
nightly 2>&1 > /root/answers/nightly.out
cat /root/answers/nightly.out
nightly > /root/answers/nightly.out 2>&1
cat /root/answers/nightly.out
```

Line by line: run it plainly; run it with the wrong order and show the file; run it with the right
order and show the file again. Each `>` empties the file first, so the last `cat` shows only the last
run.

### What happened

With no redirection, all five lines reached the terminal, mixed. The wrong order printed the warning
and the error on screen, and the file held only the three progress lines. The right order put all
five into the file, three progress lines and two problems:

```text
nightly: report sales.csv written
nightly: warning: /srv/share/scans is not readable, skipped
nightly: report staff.csv written
nightly: error: mail server did not answer, reports not sent
nightly: done, 2 reports
```

`2>&1` doesn't mean "join stderr to stdout forever". It is a one-off copy of where door 1 leads at
that moment. bash duplicates descriptor 1 onto descriptor 2, so both refer to the same open file
(bash(1), "Duplicating File Descriptors"). Bash also accepts `&> file` as a short form of
`> file 2>&1`.

Why not simply `> file 2> file`? Try it. The shell opens the file twice, and each opening keeps its
own position in the file, like two people writing on one page, each with their own pen and no idea
where the other is. The streams overwrite each other:

```bash on:srv1
nightly > /tmp/c 2> /tmp/c
cat /tmp/c
```

```text
nightly: warning: /srv/share/scansnightly: report staff.csv nightly:nightly: done, 2 reports
ot answer, reports not sent
```

<details class="deeper"><summary>Going deeper: how the lines got mangled</summary>

Both openings start at the beginning of the empty file. The first progress line goes in at the start
through door 1. Then the warning arrives through door 2, whose position is still at the start, so it
writes over the progress line. Each later line is written at its own door's position, partly over
lines from the other door. What is left is pieces of several lines.

</details>

With `2>&1`, the two doors share one opening and one position (dup(2)), so each line lands after the
previous one.

<details class="deeper"><summary>Going deeper: why the order in a file can differ from the screen</summary>

Here the five lines kept their order in the file. With some programs they don't, and the reason is
buffering inside the program, not the shell. A program written in C usually writes through its
standard input/output library (stdio), which can save output up and write it later in one piece. Its
manual page names three kinds: unbuffered, line buffered (written at each newline) and block buffered
(saved up and written as a block).

The defaults are what matter. "Normally, all files are block buffered"; a stream that refers to a
terminal is line buffered; and standard error "is always unbuffered by default"
([setbuf(3)](https://man7.org/linux/man-pages/man3/setbuf.3.html)).

So on your screen such a program's
lines appear as it writes them. Send both doors into a file, and its error lines go in at once while
its normal lines wait in a block, so an error can land in the file above the progress line that came
before it. When the order of a log matters, check it against the program's own timestamps.

</details>

```quiz
question: "You run find / -name '*.conf' 2>&1 > found.txt. Where do the Permission denied messages go?"
choices:
  - text: "To the terminal"
    correct: true
    why: "2>&1 is applied first, when door 1 still leads to the terminal; then > moves only door 1 to found.txt."
  - text: "Into found.txt, mixed with the names"
    why: "That needs > found.txt 2>&1: the copy has to be made after door 1 points at the file."
  - text: "Nowhere: 2>&1 throws stderr away"
    why: "2>&1 copies a destination; only /dev/null throws output away."
```

```quiz
question: "What decides which of nightly's lines go into a file: nightly or the shell?"
choices:
  - text: "The shell, before nightly starts"
    correct: true
    why: "nightly only writes to doors 1 and 2; the shell already decided where those lead."
  - text: "nightly, by looking at the command line"
    why: "A program never sees its redirections: the shell removes them and sets up the doors itself."
```

<details class="deeper"><summary>Going deeper: the door for errors, and fork-exec</summary>

**Standard error.** Who added the door for errors, and when, is told in `shell-first-steps-files-and-pipes`, Going deeper: where redirection, standard error and /proc came from.

**Fork and exec.** McIlroy credits Ritchie with "basic notions such as fork-exec"
([McIlroy, 1987](https://mcilroy.cs.dartmouth.edu/reader.pdf)), the two steps the shell uses to
start a program.

</details>

## Part 2 — Throwing output away and keeping a copy: /dev/null and tee

### The idea

Two everyday wishes.

- "I don't want to see this at all." Send it to `/dev/null`. It is a **device file**: a name in the
  tree that leads to the kernel instead of a disk. It accepts every write and keeps nothing. Reading
  it gives "end of file" at once (null(4)).
- "I want to see it *and* keep it." A redirection can't do that, because a door leads to exactly one
  place. `tee` can. It reads its stdin and writes each piece both to its stdout and to every file you
  name. The name comes from a plumber's T-joint.

### See it

```bash on:srv1
ls -l /dev/null
wc -c /dev/null
nightly 2>/dev/null
```

```text
crw-rw-rw- 1 root root 1, 3 Dec 15 16:20 /dev/null
0 /dev/null
nightly: report sales.csv written
nightly: report staff.csv written
nightly: done, 2 reports
```

What the three commands showed:

- `ls -l`: the first letter `c` marks a character device, one kind of device file. Where a file's size
  would be, a device shows two numbers, `1, 3`, which identify the device to the kernel. The
  permissions `rw-rw-rw-` mean everyone may write to it.
- `wc -c` counts bytes: `/dev/null` holds 0, however much has been written to it.
- `nightly 2>/dev/null`: the three progress lines came through door 1 to the screen. The two problem
  lines went through door 2 into `/dev/null` and vanished.

`nightly`'s own log already has the lines of two earlier runs, three lines each:

```bash on:srv1
cat /var/log/nightly/nightly.log
```

```text
nightly: report sales.csv written
nightly: report staff.csv written
nightly: done, 2 reports
nightly: report sales.csv written
nightly: report staff.csv written
nightly: done, 2 reports
```

`tee FILE` empties `FILE` first, like `>`. `tee -a FILE` adds at the end, like `>>` (GNU Coreutils
manual).

The POSIX standard asks two things of tee that explain how it behaves in a pipeline. It must not hold
output back: tee "is not allowed to use" the fully buffered or line-buffered writes of the C library,
so each piece it reads is passed on without waiting for more.

And it must not ignore a failed write:
"Historical implementations ignore write errors", which POSIX.1-2024 "explicitly" forbids. Append
mode must behave as if the file were opened for appending, so every write goes to the current end of
the file ([POSIX, tee](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/tee.html)).

GNU tee adds a choice about failures. By default it exits at once if writing to a pipe fails, and
reports errors writing to anything else; its output-error option and its -p option change that
([tee(1)](https://manpages.debian.org/trixie/coreutils/tee.1.en.html)). You meet this when the program
after tee stops reading early.

```show
title: "stderr into /dev/null, stdout through tee into two places"
text: "Step through nightly 2>/dev/null | tee -a /var/log/nightly/nightly.log."
simplifies: "One line of each kind is drawn; the pipe's buffer, and tee reading in blocks rather than lines, are left out."
stage:
  nodes:
    nightly: {at: [60, 130], icon: "⚙", label: "nightly"}
    devnull: {at: [60, 260], icon: "🕳", label: "/dev/null"}
    tee: {at: [280, 130], icon: "⑂", label: "tee -a"}
    term: {at: [500, 40], icon: "🖥", label: "terminal"}
    log: {at: [500, 220], icon: "📄", label: "nightly.log"}
  links:
    - nightly-devnull
    - {nightly-tee: pipe}
    - tee-term
    - tee-log
tables:
  "nightly.log":
    columns: [line, text]
    rows:
      - ["1-6", "two earlier runs"]
simulate:
  - caption: "The shell makes a pipe: nightly's door 1 is its writing end and tee's door 0 its reading end. 2>/dev/null puts the null device behind nightly's door 2."
    ports: {nightly:devnull: {text: "fd 2", tone: muted}, nightly:tee: {text: "fd 1", tone: info}}
  - caption: "nightly writes a warning to door 2. The null device accepts it and keeps nothing."
    send: [{from: nightly, to: devnull, label: "warning…", color: "#c92a2a"}]
  - caption: "nightly writes a progress line to door 1. It goes into the pipe, and tee reads it."
    send: [{from: nightly, to: tee, label: "report…", color: "#2b8a3e"}]
  - caption: "tee writes what it read twice: to its own stdout, the terminal, and to the log, which -a opened for adding at the end."
    send: [{from: tee, to: term, label: "report…", color: "#2b8a3e"}, {from: tee, to: log, label: "report…", color: "#2b8a3e"}]
    tables: {"nightly.log": {set: [["7", "nightly: report sales.csv written"]]}}
```

**Predict.** What would `nightly 2>/dev/null | tee /var/log/nightly/nightly.log` (without `-a`) leave in the log?

**Task 2.** Add this run's progress lines, and only those, to the end of `nightly`'s log while watching them on screen:

```bash on:srv1
nightly 2>/dev/null | tee -a /var/log/nightly/nightly.log
wc -l /var/log/nightly/nightly.log
```

| Piece | Does |
|---|---|
| `2>/dev/null` | throws `nightly`'s problem lines away |
| `\|` | sends its progress lines into the pipe |
| `tee -a …nightly.log` | shows each line on screen and adds it to the end of the log |
| `wc -l …nightly.log` | counts the log's lines afterwards |

### What happened

The three progress lines appeared on screen, and the log grew from 6 lines to 9: the two earlier runs
plus this one. Without `-a`, `tee` would have emptied the log first and left 3 lines, and two runs of
history would be gone.

The pipe carries only door 1. So the errors would have reached the terminal even without
`2>/dev/null`; they never enter a pipe unless you write `2>&1` before the `|`.

Throwing stderr away is a habit worth questioning. Here the errors said the reports were never
mailed. A better home for them is a file of their own, `2>> /var/log/nightly/errors.log`, so the next
person can see what went wrong.

A pipeline also changes what "did it work?" means. Every command ends with a number, its **exit
status**, where 0 means success. Bash says the return status of a pipeline "is the exit status of
the last command, unless the pipefail option is enabled"
([bash(1)](https://manpages.debian.org/trixie/bash/bash.1.en.html)).

In this task the last command is
tee, which succeeds as long as it can write. A scheduled job that ran this pipeline would look
successful even on a night when the job before tee failed. Setting bash's pipefail option makes the
pipeline fail when any command in it fails.

<details class="deeper"><summary>Going deeper: inside the pipe</summary>

A pipe is a small buffer in the kernel, and both programs run at the same time. The Linux pipe manual
page gives the rules that keep them in step. Reading from an empty pipe waits "until data is
available". Writing to a full pipe waits until the reader has made room. Since Linux 2.6.11, a pipe
has a capacity of 16 pages, which is 65,536 bytes on a system with 4096-byte pages
([pipe(7)](https://man7.org/linux/man-pages/man7/pipe.7.html)). So a slow reader slows the writer
down, and nothing is lost.

The ends matter too. When every writer has closed its end, the reader sees end of file, which is how
tee knows the job has finished. When the reader has gone, the next write raises a broken-pipe signal
in the writer, or fails with an error if the writer ignores that signal. That is how the first
program in a pipeline learns that the command after it, such as a head command that wanted only one
line, has stopped reading.

**Pipes.** Where pipes came from, from McIlroy's idea to Thompson's night of work and the vertical bar, is told in `shell-primer`, Going deeper: where redirection and pipes came from; `shell-first-steps-files-and-pipes` tells how the first one-descriptor pipes became two.

</details>

```quiz
question: "nightly | tee copy.txt prints all five lines on screen, but copy.txt holds only three. Why?"
choices:
  - text: "The pipe carries only stdout; the two errors went straight from nightly's door 2 to the terminal"
    correct: true
    why: "tee only sees what comes through its stdin, and only door 1 was connected to the pipe."
  - text: "tee drops lines that contain the word error"
    why: "tee copies everything it reads; it never looks at the content."
  - text: "copy.txt was emptied halfway through"
    why: "tee empties the file once, when it opens it at the start."
```

## Part 3 — Here-documents: input written into the command

### The idea

Sometimes the input a command needs is a few lines you already know: a short script, a piece of
configuration, a message. A **here-document** lets you write those lines right after the command.
You end them with a word of your choice, called the **delimiter**, on a line by itself. The shell
collects the lines and gives them to the command on its stdin (bash manual, Here Documents).

Combined with `cat > file`, that writes a file without opening an editor: `cat` copies its stdin,
the lines, to its stdout, the file.

The problem it answers is old. In the first Unix shell, commands and data were interleaved in a
script with "no way to mark the end of embedded data files", so a program could swallow lines meant
for the shell ([McIlroy, 1987](https://mcilroy.cs.dartmouth.edu/reader.pdf)). The delimiter word of
a here-document is an end marker of exactly that kind: the shell, not the program, decides where the
data stops.

### How expansion works inside one

How you write the delimiter decides whether the shell changes the lines first. This is the one
choice that matters every time you write a here-document, because it decides whether a dollar sign
in the text belongs to you now or to the program later:

| You write | The shell, before giving the lines to the command | Use it for |
|---|---|---|
| `<<EOF` | expands `$variables`, `$(commands)` and backslashes in the lines | text that should contain this host's values now |
| `<<'EOF'` (any quoting of the word) | changes nothing | scripts and configuration that contain `$` of their own |

Two of those expansions appear below. `$(hostname)` is replaced by the output of the command
`hostname`, this machine's name. `$1` is the first argument given to a script; your interactive shell
was given none, so here `$1` is empty:

```bash on:srv1
cat <<EOF
echo "Hello, $1"
written on $(hostname)
EOF
```

```text
echo "Hello, "
written on srv1
```

The shell replaced `$1` with nothing and `$(hostname)` with `srv1` before `cat` saw the lines.

```show
title: "The shell reads a here-document before the command starts"
text: "Step through cat > /usr/local/bin/greet <<'EOF' with two lines and the closing EOF."
simplifies: "Where bash keeps the collected lines (a pipe or a temporary file, depending on their size) is left out; cat sees only its stdin either way."
stage:
  nodes:
    shell: {at: [60, 130], icon: "⌨", label: "bash"}
    cat: {at: [280, 130], icon: "⚙", label: "cat"}
    file: {at: [500, 130], icon: "📄", label: "/usr/local/bin/greet"}
  links:
    - {shell-cat: stdin}
    - {cat-file: stdout}
tables:
  "lines collected":
    columns: [line, "as typed", "cat receives"]
    rows: []
simulate:
  - caption: "The shell sees <<'EOF' and keeps reading lines from you, the prompt now >, until a line that is exactly EOF."
    tables: {"lines collected": {set: [["1", "#!/bin/sh", "#!/bin/sh"]]}}
  - caption: "The quoted 'EOF' means no expansion: $1 stays $1. With a bare EOF it would have become empty here, while you typed."
    tables: {"lines collected": {set: [["2", "echo \"Hello, $1\"", "echo \"Hello, $1\""]]}}
  - caption: "The EOF line ends the document and is not part of it. The shell sets up > greet and starts cat with the lines behind its door 0."
    send: [{from: shell, to: cat, label: "2 lines", color: "#1c7ed6"}]
  - caption: "cat copies its stdin to its stdout, which is the new file. $1 will only be filled in later, each time the script runs."
    send: [{from: cat, to: file, label: "2 lines", color: "#2b8a3e"}]
```

**Predict.** If you wrote the script below with `<<EOF` instead of `<<'EOF'`, what would `greet Ann` print?

**Task 3.** Write a script `/usr/local/bin/greet` that prints `Hello,` and the name it is given, make it executable, and run it:

```bash on:srv1
cat > /usr/local/bin/greet <<'EOF'
#!/bin/sh
echo "Hello, $1"
EOF
chmod 755 /usr/local/bin/greet
cat /usr/local/bin/greet
greet Ann
```

What each line does:

| Line | Does |
|---|---|
| `cat > /usr/local/bin/greet <<'EOF'` | starts the here-document; `cat` will write the lines into the new file |
| `#!/bin/sh` | the script's first line: it tells the kernel to run the file with the shell `/bin/sh` |
| `echo "Hello, $1"` | the script's work: print `Hello,` and its first argument |
| `EOF` | ends the here-document |
| `chmod 755 …` | makes the file executable: everyone may run it, only the owner may change it |
| `cat /usr/local/bin/greet` | shows what was written |
| `greet Ann` | runs the script with one argument, `Ann` |

`greet` runs by name because `/usr/local/bin` is one of the folders bash searches for commands, the
folders listed in `PATH` (the primer and `shell-environment-variables` explain it).

### What happened

`cat` showed `$1` in the file, untouched, and `greet Ann` printed `Hello, Ann`: when the script runs,
`$1` is its first argument.

With a bare `<<EOF`, the shell would have replaced `$1` while you typed, with your own shell's empty
first argument. The file would say `echo "Hello, "`, and `greet Ann` would print `Hello,` alone.

The closing word must be alone on its line. With a space after it, the shell doesn't recognize it and
keeps reading. `<<-EOF` also strips tab characters from the start of each line, so a here-document
inside an indented script can be indented with tabs.

<details class="deeper"><summary>Going deeper: the exact rules, and here-strings</summary>

The bash manual page spells out what "quoted" means. The delimiter word itself is never expanded. If
any part of it is quoted, the delimiter is the word with its quotes removed, and the lines are passed
on untouched. If no part is quoted, the lines go through parameter expansion, command substitution
and arithmetic expansion, and a backslash is then needed to keep a literal backslash, dollar sign or
backquote. The closing line must hold the delimiter only, "with no trailing blanks"
([bash(1)](https://manpages.debian.org/trixie/bash/bash.1.en.html)).

Bash also has a one-line relative, the here-string: three less-than signs, then a word. The word is
expanded, a newline is added, and the result is given to the command on its standard input. It suits
feeding one short value to a command that only reads stdin.

</details>

```quiz
question: "A here-document writes a cron line that contains $(date +%F). You want the date worked out each time the job runs, not today. Which do you use?"
choices:
  - text: "<<'EOF', so the shell leaves $(date +%F) in the text"
    correct: true
    why: "Quoting the delimiter turns off all expansion, so the text is written exactly as typed."
  - text: "<<EOF, so the date is filled in"
    why: "The date would be filled in once, now, as you write the file."
  - text: "Either: the shell never expands inside a here-document"
    why: "It does, unless any part of the delimiter word is quoted."
```

<details class="deeper"><summary>Going deeper: where here-documents came from</summary>

**Here-documents.** McIlroy recalls that the first Unix shell read its commands from the same
standard input as the programs it started, so commands and data were interleaved in a script. "There
was no way to mark the end of embedded data files", and a program could swallow lines meant for the
shell. He says none of these problems was addressed until "the Bourne shell solved them all at once"
in the Seventh Edition ([McIlroy, 1987](https://mcilroy.cs.dartmouth.edu/reader.pdf)).

</details>

## Part 4 — xargs: from lines of input to arguments

### The idea

Some programs read stdin: `grep`, `sort`, `wc`. Others only take **arguments**, the words after the
command name: `rm`, `gzip`, `mkdir`, `ls`. Piping a list into one of those does nothing useful,
because it never reads its door 0:

```bash on:srv1
echo /srv/archive/web-2026-12.log | ls
```

```text
answers
```

`ls` ignored the path coming down the pipe. With no arguments, it listed the current directory,
`/root`, which holds only the `answers` folder.

`xargs` is the adapter. It reads words from its stdin and runs a command with them as arguments (GNU
Findutils manual). Lab `shell-files-find` mentioned it after `find -print0`; here it reads an
ordinary list.

Why not just paste the whole list onto the command line? Because the kernel limits how much a new
program can be given. The limit covers the arguments and the environment (the named values a program
inherits from the shell) together. On Linux 2.6.23 and later, on most architectures, they may use at
most a quarter of the allowed stack size, and one argument may be at most 32 pages. Beyond that, the
kernel refuses to start the program because the argument list is too large
([execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html)).

POSIX requires xargs to keep each
command line it builds at least 2048 bytes under the system's limit
([POSIX, xargs](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html)). As the card
below notes, xargs then splits a very long list over several commands.

### What xargs is used for

The POSIX rationale names "the classic application" of xargs as feeding names from the find command,
and says xargs is also used "to enforce an upper limit on memory required to launch a process"
([POSIX, xargs](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html)).

The rationale also admits a wart. The way xargs splits and unquotes its input is "not the same as in
the shell", and the two "were not made consistent here because existing applications depend on the
current rules". That is the trap in the next section: a name that looks fine to you and to the shell
can be two arguments to xargs.

### How xargs splits its input

By default, `xargs` splits its input at spaces, tabs and newlines, and treats quotes and backslashes
specially. So a name with a space becomes two arguments. GNU `xargs -d '\n'` splits on newlines only
(`\n` is the newline), so each line is one argument.

The GNU manual page is blunt about the default: because file names "can contain blanks and newlines,
this default behaviour is often problematic". Its answer for names you didn't write is the -0
option, where each item ends with a null byte instead of a blank. The program producing the list
writes null bytes too, as find does with its -print0 action
([xargs(1)](https://manpages.debian.org/trixie/findutils/xargs.1.en.html)).

Each option below changes one thing about the commands xargs builds: whether you see them, how many
arguments go in each, and where the arguments go. The ones you will use:

| Option | Does | Example |
|---|---|---|
| `-t` | prints each command on stderr before running it | see what it will do |
| `-n N` | at most N arguments per command | `xargs -n 2 echo` |
| `-I{}` | one command per line, `{}` replaced by the line | `xargs -I{} cp {} /backup/` |

The first line below shows the list the ticket gave you. The second feeds five one-letter lines to
`xargs -n 2 echo`, to show how it groups arguments:

```bash on:srv1
cat /srv/archive/compress.list
printf 'a\nb\nc\nd\ne\n' | xargs -n 2 echo
```

```text
/srv/archive/web-2026-11.log
/srv/archive/mail-2026-11.log
/srv/archive/old app.log
a b
c d
e
```

The list has three lines, and the third name contains a space. `xargs -n 2` ran `echo` three times:
with `a b`, with `c d`, and with the `e` left over.

```show
title: "xargs turns a list into one gzip command"
text: "Step through the list, how xargs groups the words it reads, and the one gzip command it built in Task 4."
simplifies: "The ls -l after Task 4 is left out. xargs may split a very long list over several commands to stay under the system's limit on argument size; three names fit in one."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "shell-text-streams, GNU xargs on pyite/linux (README, Part 4 and Task 4)"}
simulate:
  - caption: "The ticket's list has three lines, one file name each. The third name has a space in it."
    run:
      cmd: cat /srv/archive/compress.list
      out: |
        /srv/archive/web-2026-11.log
        /srv/archive/mail-2026-11.log
        /srv/archive/old app.log
      hl: {"old app.log": warn}
  - caption: "xargs turns words from its input (stdin) into a command's words (arguments). With -n 2 it puts at most two in each command, so echo runs three times."
    run:
      cmd: "printf 'a\\nb\\nc\\nd\\ne\\n' | xargs -n 2 echo"
      out: |
        a b
        c d
        e
      hl: {"a b": info}
  - caption: "By default xargs splits at every space too, so old app.log would become two names that don't exist, and gzip would fail on both. -d '\\n' splits at new lines only. -t printed the one gzip it built: three names, the third quoted as one argument."
    run:
      cmd: "xargs -t -d '\\n' gzip < /srv/archive/compress.list"
      out: "gzip /srv/archive/web-2026-11.log /srv/archive/mail-2026-11.log '/srv/archive/old app.log'"
      hl: {"'/srv/archive/old app.log'": ok}
```

**Predict.** What will `xargs -t gzip < /srv/archive/compress.list` do with the third line?

**Task 4.** Compress exactly the logs listed in `/srv/archive/compress.list`, and nothing else:

```bash on:srv1
xargs -t -d '\n' gzip < /srv/archive/compress.list
ls -l /srv/archive
```

| Piece | Does |
|---|---|
| `xargs` | builds a command from the words it reads |
| `-t` | prints that command before running it |
| `-d '\n'` | one argument per line, so `old app.log` stays whole |
| `gzip` | the command to build: it compresses each file it is given, replacing `name` with `name.gz` |
| `< /srv/archive/compress.list` | puts the list behind `xargs`'s door 0 |
| `ls -l /srv/archive` | shows the folder afterwards |

### What happened

`-t` printed the command `xargs` built, one `gzip` with three arguments:

```text
gzip /srv/archive/web-2026-11.log /srv/archive/mail-2026-11.log '/srv/archive/old app.log'
```

The quotes around the third name show it is one argument. `ls -l` then shows the three listed logs as
`.gz` files, while `web-2026-12.log`, which wasn't on the list, is untouched.

Had you run plain `xargs -t gzip`, the third name would have been split. `gzip` would have said
`/srv/archive/old: No such file or directory` and `app.log: No such file or directory`. `xargs`
would then have ended with exit status 123, `xargs`'s signal that a command it ran failed.

GNU xargs uses a few more numbers so that a script can tell failures apart
([xargs(1)](https://manpages.debian.org/trixie/findutils/xargs.1.en.html)):

| Exit status | Means |
|---|---|
| 123 | a command it ran exited with a status from 1 to 125 |
| 124 | a command exited with 255; xargs then stops at once |
| 125 | a command was killed by a signal |
| 126 | the command could not be run |
| 127 | the command was not found |

POSIX itself reserves 1 to 125 for failures, with 126 and 127 for a utility that
could not be invoked or found, and doesn't say which value in 1 to 125 xargs should
use, which is why 123 is a GNU detail rather than a rule for
every system ([POSIX, xargs](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html)).

<details class="deeper"><summary>Going deeper: empty lists and running in parallel</summary>

Two more GNU options are worth knowing before you use xargs on real lists. With -r, xargs does not
run the command at all if its input holds nothing but blanks, which matters when the list is the
output of a search that found nothing. With -P, xargs runs up to that many commands at once; "the
default is 1" ([xargs(1)](https://manpages.debian.org/trixie/findutils/xargs.1.en.html)). The POSIX
rationale ties its own sequential rule to history: "historical scripts using xargs assumed
sequential execution" ([POSIX, xargs](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html)).

</details>

`xargs` read its list through door 0 from a `<` redirection. That is Part 1 again: the same tools,
combined.

```quiz
question: "You run cat names.txt | xargs rm, and one line of names.txt is my report.txt. What does rm try to delete?"
choices:
  - text: "Two files, my and report.txt"
    correct: true
    why: "xargs splits on blanks by default, so the line becomes two arguments; xargs -d '\\n' keeps it whole."
  - text: "The file my report.txt"
    why: "Only if xargs splits on newlines alone (-d '\\n') or the list is NUL-separated (-0)."
  - text: "Nothing: rm doesn't read its stdin"
    why: "That is true of rm, which is exactly why xargs turns the list into arguments for it."
```

<details class="deeper"><summary>Going deeper: where xargs came from</summary>

**xargs.** The GNU manual page says xargs "was invented by Herb Gellis at Bell Labs"
([xargs(1)](https://manpages.debian.org/trixie/findutils/xargs.1.en.html)). The POSIX rationale adds
that it "was usually found only in System V-based systems" before the standard took it in
([POSIX, xargs](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html)).

</details>

## Summary

- Every program starts with three numbered file descriptors: 0 for input, 1 for results and 2 for errors. It writes to a number, and the shell decides beforehand where each number leads.
- Redirections are applied from left to right. 2>&1 copies where descriptor 1 leads at that moment, so it goes after the file redirection.
- You captured all five lines of the nightly job in one file, and saw the other order leave the errors on the screen.
- The null device accepts every write and keeps nothing. tee copies its input both to the screen and to a file, and you used its append option to add to the log without emptying it.
- A pipe carries only standard output. A pipeline reports only the exit status of its last command unless bash's pipefail option is set.
- A here-document gives a command the lines that follow it. Quoting the delimiter stops the shell from expanding what is inside, which is how your script kept its own $1.
- xargs turns words from its input into arguments for programs that don't read standard input. You split on newlines only, so that the file name with a space stayed whole.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| File descriptor | The number of an entry in a process's table of open files | Three numbered doors |
| Standard input, output and error | Descriptors 0, 1 and 2, open before a program's first line runs | Three numbered doors |
| Redirection | An instruction to the shell to change where a descriptor leads before the program starts | What a redirection does |
| Pipe | A small kernel buffer that joins one program's output to the next one's input | What a redirection does, Part 2 |
| Fork and exec | Copying the shell, then replacing the copy with the program | What a redirection does |
| Buffering | A program saving up output and writing it later in one piece | Part 1 |
| Device file | A name in the tree that leads to the kernel instead of a disk | Part 2 |
| pipefail | The bash option that makes a pipeline fail when any command in it fails | Part 2 |
| Here-document | Input lines written right after the command, up to a closing word | Part 3 |
| Delimiter | The word that ends a here-document; quoting it turns expansion off | Part 3 |
| Argument | A word after the command name, passed to the program when it starts | Part 4 |
| Exit status | The number every command ends with; 0 means success | Part 2 |

## Verify

```console
labctl check shell-text-streams
```

The **Checks** panel runs the same checks.

## Security lens

- `2>/dev/null` hides evidence as well as noise. An attacker's script may silence its errors the same
  way, and so can a careless scheduled (cron) job that fails every night unseen.
- A list fed to `xargs rm` is a list of things to delete. A file name with a space, or one that starts
  with `-`, can make it delete something else. Read the list first, use `-t`, and prefer
  `find -print0 | xargs -0` for names you didn't write.
- A here-document with an unquoted delimiter runs `$(...)` while you write it. Pasting text from a
  web page into `<<EOF` can run commands hidden in it; quote the delimiter.
- Notice it: `ls -l /proc/<PID>/fd` shows which files a running process has open, including a log it
  is writing to that you didn't expect.
- Even a careful list has a gap in time. The GNU manual page warns that "it is not possible for xargs
  to be used securely", because there is always a time gap between producing the list and the
  command acting on it, in which someone else can change what a name points to; it points to find's -execdir action instead
  ([xargs(1)](https://manpages.debian.org/trixie/findutils/xargs.1.en.html)).
- A pipeline reports only its last command's status unless bash's pipefail option is set, so a
  failing job piped into tee looks like a success to whatever checks it.

## Further consideration

1. A service started by systemd has no terminal. Where would you expect its doors 1 and 2 to lead, and how could you check with `/proc`?
2. `tee` can write to a file you can't write to if it runs with more privilege than you, as in `echo line | sudo tee -a /etc/hosts`. Why does `sudo echo line >> /etc/hosts` not work?
3. A script you inherit ends every command with `> /dev/null 2>&1`. What would you change before you trust it to run unattended, and what would you lose by changing nothing?

## Reference

- [GNU Bash manual, Redirections](https://www.gnu.org/software/bash/manual/html_node/Redirections.html): left-to-right processing, `>`, `>>`, `2>&1` and its ordering example, `&>`, here-documents, quoted delimiters and `<<-` (Concepts, Parts 1 and 3)
- [proc(5), /proc/pid/fd](https://man7.org/linux/man-pages/man5/proc_pid_fd.5.html): one symbolic link per open file descriptor (Part 1)
- [dup(2)](https://man7.org/linux/man-pages/man2/dup.2.html) and [open(2)](https://man7.org/linux/man-pages/man2/open.2.html): a duplicated descriptor shares the open file description and its offset; two opens have separate offsets (Part 1)
- [fork(2)](https://man7.org/linux/man-pages/man2/fork.2.html) and [execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html): making a new process and loading a program into it; a script's `#!` first line naming its interpreter; the limits on the size of arguments since Linux 2.6.23 (Part 1 card, Parts 3 and 4)
- [stdin(3)](https://man7.org/linux/man-pages/man3/stdin.3.html): descriptors 0, 1 and 2 and their conventional use, and the C11 and POSIX.1-2008 rule that all three are open at startup (Concepts)
- [null(4)](https://man7.org/linux/man-pages/man4/null.4.html): `/dev/null` discards writes and reads as end of file; a character device with numbers 1, 3 (Part 2)
- [GNU Coreutils manual, `tee` invocation](https://www.gnu.org/software/coreutils/manual/html_node/tee-invocation.html): copying stdin to stdout and files, `-a` (Part 2)
- [GNU Bash manual, Positional Parameters](https://www.gnu.org/software/bash/manual/html_node/Positional-Parameters.html) and [Command Substitution](https://www.gnu.org/software/bash/manual/html_node/Command-Substitution.html): `$1` and `$(…)` (Part 3)
- [chmod(1)](https://man7.org/linux/man-pages/man1/chmod.1.html): the numeric mode 755 (Part 3)
- [GNU Findutils manual, Invoking xargs](https://www.gnu.org/software/findutils/manual/html_node/find_html/Invoking-xargs.html): default splitting, `-d`, `-t`, `-n`, `-I`, exit status 123 (Part 4)
- [GNU Gzip manual](https://www.gnu.org/software/gzip/manual/gzip.html): each file replaced by one with the `.gz` extension (Part 4)
- M. D. McIlroy, "A Research UNIX Reader: Annotated Excerpts from the Programmer's Manual, 1971-1986", AT&T Bell Laboratories Computing Science Technical Report 139, 1987, [PDF](https://mcilroy.cs.dartmouth.edu/reader.pdf): diagnostics on standard output, self-identifying diagnostics, fork-exec, the dash and descriptor files, the early shell's mixing of commands and data (Concepts, Part 3, Introduction, Going deeper folds)
- [Wikipedia, Unix philosophy](https://en.wikipedia.org/wiki/Unix_philosophy): the 1978 Bell System Technical Journal foreword by McIlroy, Pinson and Tague, as cited there; checked against the foreword itself on the [Internet Archive](https://archive.org/stream/bstj57-6-1899/bstj57-6-1899_djvu.txt) (Concepts)
- [bash(1), Debian trixie](https://manpages.debian.org/trixie/bash/bash.1.en.html): /dev/stdin and /dev/fd names, expansion of the redirection word, noclobber, descriptors above 9, here-document rules and here-strings, pipeline exit status and pipefail (Concepts, Parts 2 and 3, Security lens)
- [setbuf(3)](https://man7.org/linux/man-pages/man3/setbuf.3.html): unbuffered, line-buffered and block-buffered streams and their defaults (Part 1)
- [pipe(7)](https://man7.org/linux/man-pages/man7/pipe.7.html): blocking reads and writes, end of file, the broken-pipe signal, pipe capacity since Linux 2.6.11 (Part 2)
- [POSIX, tee](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/tee.html) and [tee(1), Debian trixie](https://manpages.debian.org/trixie/coreutils/tee.1.en.html): no buffering, write errors not ignored, append mode; GNU tee's behavior on write errors and -p (Part 2)
- [POSIX, xargs](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html): the command-line size rule, exit statuses 1 to 125, and the rationale on System V origins, find, quoting rules and sequential execution (Part 4, Part 4 Going deeper)
- [xargs(1), Debian trixie](https://manpages.debian.org/trixie/findutils/xargs.1.en.html): Herb Gellis, the warning on blanks in names, -0, -r, -P, the exit statuses 123 to 127, the security note in BUGS (Part 4, Security lens, Part 4 Going deeper)
