# Finding answers: man, info, help and type

## Introduction

**What it is, and the problem.** A Linux server carries the documentation for the exact versions of the programs it has installed: manual pages, longer info manuals, a folder of notes per package, and bash's own help. A web search finds whichever version it finds. The catch is reaching the right page: one name can be a command, a system call and a file format, each in its own section of the manual, and some commands are not programs at all and have no page of their own. This lab opens the manual in the right section, searches all of it for a word, and asks bash about the commands it runs itself.

**Where it came from.** The module's primer, `shell-primer`, tells how Unix began. The manual pages began as a fix for a people problem, in a format Dennis Ritchie set out in the system's first years ([McIlroy, A Research UNIX Reader](https://mcilroy.cs.dartmouth.edu/reader.pdf), §1.2); `shell-first-steps-commands` tells the story, in Going deeper: where man pages and ping came from.

**Where this lab fits.** This is lab 1 of four in the series `shell-environment`, after the series `shell-text`. It goes past the `--help` of `shell-first-steps-commands`. The next labs, `shell-environment-variables`, `shell-environment-startup-files` and `shell-environment-archives`, use `type` and `help` from here and the manual pages of the programs they teach.

## Before you start

- `shell-first-steps-commands`: `--help`, and how help text marks options with `[ ]`, `{ a | b }` and words in capitals.
- shell-first-steps-files-and-pipes: `less`, and searching inside it.
- `shell-text-editing`: searching for text from inside a full-screen program.

This is lab 1 of a series of four.

## Scenario

You can move around `srv1`'s files and cut its text into answers. Soon you will change how its shell starts and what its users inherit. Before that, learn where the server itself keeps the answer to "what does this option do?". In this lab you open the manual in the right section, search all of it for a word, and ask `bash` about the commands it runs without any program at all.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

Open a terminal on `srv1` from the topology; you are `root`, the administrator account. Every output in this workbook was captured on this lab's `srv1`.

**What's real here.** `srv1` is a container: a walled-off part of the lab's virtual machine that shares the machine's kernel but has its own files, users and programs. It runs a real Debian 13 system. For this lab that makes no difference: the manual pages, the info manuals and the `/usr/share/doc` folders are the real Debian 13 packages, read with the real tools. The one gap is noted where it matters (section 2 and 3 pages, below).

## Concepts for this lab

### Where the answers live

The plain idea: a program's documentation is installed on the server together with the program. So it describes the version you actually have, not whatever version a web search finds. `--help` (lab `shell-first-steps-commands`) is the short summary a program prints about itself. For the full story, a Debian server has four places to look:

| Place | Read with | Holds | Example |
|---|---|---|---|
| manual pages | `man` | one page per command, file format or concept, in numbered sections | `man tar` |
| info manuals | `info` | longer manuals from the GNU project (GNU's Not Unix, the free software project behind bash and coreutils, the package of basic commands such as ls and cp), split into linked nodes like a small web site | `info coreutils` |
| package documents | `less`, `zcat` | read-me files, change logs and the license of each package | `/usr/share/doc/tar/` |
| the shell's help | `help` | the commands built into `bash` itself | `help cd` |

Parts 1 and 2 use the first three. Part 3 is about the last row: commands that live inside `bash` and have no manual page of their own.

The manual pages are the oldest of the four ([McIlroy, A Research UNIX Reader](https://mcilroy.cs.dartmouth.edu/reader.pdf), §1.2).

Doug McIlroy, who was part of the group at Bell Labs that made Unix, names the trade-off. The early pages were terse and informal, which made it easy to keep the online copy accurate as the system changed, and suited people who knew what fact they wanted. Beginners, who didn't know what to look for, could find the same pages frustrating.

### The manual is split into sections

The same name can mean different things. `passwd` is a command that changes a password, and `/etc/passwd` is the file that lists accounts. The manual keeps them apart in numbered **sections**, like the shelves of a library. man(1), the manual page about `man` itself, lists them:

| Section | Holds | Example |
|---|---|---|
| 1 | programs and shell commands anyone runs | `passwd(1)`, `tar(1)` |
| 2 | system calls, the kernel's functions | `stat(2)` |
| 3 | library functions | `printf(3)` |
| 4 | special files, usually in `/dev` | `null(4)` |
| 5 | file formats and conventions | `passwd(5)`, `fstab(5)` |
| 6 | games | |
| 7 | overviews, conventions and protocols | `hier(7)`, `environ(7)` |
| 8 | administration commands, usually for root | `useradd(8)` |

Writing `passwd(5)` means "the page `passwd` in section 5". You open it with `man 5 passwd`.

Inside a section the pages are listed alphabetically. The early manual deliberately had no logical grouping of commands by topic. McIlroy explains that the relationships among pieces of knowledge are too varied to force into one order, so the manual put finding a page, and honesty, first (McIlroy, §1.2). The section and the alphabet are the whole filing system, which is why the searches in Part 2 matter.

Without a number, `man` opens the first page it finds with that name. It tries the sections in the order the `SECTION` line of `/etc/manpath.config` gives: `1 n l 8 3 0 2 …`. Section 1 comes before section 5, so a command's page wins over a file's page of the same name.

Sections 2 and 3 are for programmers, and this server has none of their pages installed; the `manpages-dev` package holds them. Part 3 shows what that changes.

### A page has fixed headings

Every page uses the same headings, so you learn to jump straight to the one you need:

| Heading | What it gives you |
|---|---|
| `NAME` | the name and a one-line description; `man -k` searches this line (Part 2) |
| `SYNOPSIS` | how to call it: the shape of the command line |
| `DESCRIPTION` | what it does |
| `OPTIONS` | the options, one by one |
| `EXAMPLES` | sample command lines |
| `FILES` | the files it uses |
| `SEE ALSO` | related pages, with their section numbers |

The fixed headings are the bargain the format strikes: every page is shaped the same, so you know where to look before you open it, at the price of a layout that suits a reference far better than a tutorial. Some pages add other headings. One old one is BUGS, the known faults; McIlroy recalls that the early manual's BUGS notes served as a constant reminder of what still needed work (McIlroy, §1.2).

`man` shows the page in **`less`**, a *pager*: a program that shows long text one screen at a time and waits for your keys. In `less`, `/word` searches forward, `n` finds the next match, `g` and `G` go to the top and the end, and `q` quits. While a page is open, everything you type goes to `less`, not to the shell, until you press `q`.

## Part 1 — The right page in the right section

### The idea

`man passwd` gives you the page about changing a password. Suppose your question is "which field of `/etc/passwd` is the home directory?". That page is the wrong one, and no amount of scrolling will find the answer. First ask the manual which pages share the name.

### See it

`man -f` (the same as the command `whatis`) prints the `NAME` line of every page with exactly that name:

```bash on:srv1
man -f passwd
```

```text
passwd (1)           - change user password
passwd (1ssl)        - OpenSSL application commands
passwd (5)           - the password file
```

Read each line as: the page's name, its section in brackets, then its one-line description. There are three pages: the command, the `passwd` subcommand of OpenSSL, a toolkit for encryption (section `1ssl`, a subsection that package adds), and the file format.

`man -w` prints where a page's file is, without opening it:

```bash on:srv1
man -w passwd
man -w 5 passwd
```

```text
/usr/share/man/man1/passwd.1.gz
/usr/share/man/man5/passwd.5.gz
```

The first line, with no section number, found section 1. The second asked for section 5. Each section is a folder (`man1`, `man5`), and each page a compressed file (`.gz`).

Now read a `SYNOPSIS`. `cp` copies files, and its page shows three ways to call it. The page opens in `less`; the `SYNOPSIS` is near the top:

```bash on:srv1
man cp
```

```text
SYNOPSIS
       cp [OPTION]... [-T] SOURCE DEST
       cp [OPTION]... SOURCE... DIRECTORY
       cp [OPTION]... -t DIRECTORY SOURCE...
```

man(1) gives the notation:

- **bold** text is typed exactly as shown (here, `cp`);
- *italic* text is yours to replace with a real value. A terminal shows it underlined or colored instead. On this page it is also in capitals (`SOURCE`, `DEST`, `DIRECTORY`);
- `[ ]` marks something optional;
- `...` means "may be repeated";
- `a|b` means one or the other, never both.

So the second line reads: "`cp`, any options, one or more sources, then a directory". The first copies one source to one destination (`DEST`). The third names the directory first, after `-t`. Press `q` to leave the page.

**Predict.** `alice`'s line in `/etc/passwd` is `alice:x:1000:1000::/home/alice:/bin/bash`. Which page will tell you what each of the colon-separated fields means, and how would you open it?

**Task 1.** Open the page that describes the file `/etc/passwd`, find which field (counting from 1) holds the user's home directory, and write that number into `/root/answers/home-field`. The first block opens a page that you read and then close with `q`. In the second block, replace `NUMBER` with your answer; `echo` prints it and `>` writes it into the file (lab `shell-text-streams`).

```bash on:srv1
man 5 passwd
```

When you have found the field, press `q`. Then type your answer line yourself, your answer in place of `NUMBER`: `echo NUMBER > /root/answers/home-field`

### What happened

`man 5 passwd` opened the file-format page. Its `DESCRIPTION` lists the seven fields in order:

```text
       /etc/passwd contains one line for each user account, with seven fields
       delimited by colons (“:”). These fields are:

       •   login name
       •   optional encrypted password
       •   numerical user ID
       •   numerical group ID
       •   user name or comment field
       •   user home directory
       •   optional user command interpreter
```

Count along `alice`'s line and the sixth field is `/home/alice`, so the answer is 6. The fifth field, the comment, is empty, which is why two colons sit together. The `x` in the second field means the scrambled password is kept in another file, `/etc/shadow`, and `SEE ALSO` points you to `shadow(5)`.

The section number decided which file `man` opened. Step through both searches:

```show
title: "How man finds a page"
text: "Step through man passwd, then man 5 passwd: the section decides which file is opened."
simplifies: "Only two of the section directories are drawn; man also checks /usr/local/share/man, other languages and a cache of preformatted pages."
stage:
  nodes:
    you: {at: [40, 130], icon: "⌨", label: "man passwd"}
    man: {at: [220, 130], icon: "⚙", label: "man"}
    man1: {at: [420, 40], icon: "📁", label: "man1"}
    man5: {at: [420, 220], icon: "📁", label: "man5"}
    less: {at: [620, 130], icon: "📄", label: "less"}
  links:
    - you-man
    - man-man1
    - man-man5
    - man1-less
    - man5-less
tables:
  "search order":
    columns: [section, "has passwd?"]
    rows:
      - ["1", ""]
      - ["5", ""]
simulate:
  - caption: "You type man passwd with no section number. man walks the sections in the order /etc/manpath.config gives: 1 first."
    send: [{from: you, to: man, label: "passwd", color: "#1c7ed6"}]
  - caption: "/usr/share/man/man1 has passwd.1.gz, so man stops there. It never looks at section 5."
    send: [{from: man, to: man1, label: "passwd.1.gz?", color: "#1c7ed6"}]
    tables: {"search order": {set: [["1", "yes: opened"]]}}
  - caption: "The page is formatted and shown in less: the command that changes a password."
    send: [{from: man1, to: less, label: "passwd(1)", color: "#2b8a3e"}]
  - caption: "man 5 passwd names the section, so man goes straight to man5 and opens the page about the file /etc/passwd. Same name, two different pages: the number picks which one you get."
    send: [{from: man, to: man5, label: "passwd.5.gz", color: "#1c7ed6"}, {from: man5, to: less, label: "passwd(5)", color: "#2b8a3e", at: 0.7}]
    tables: {"search order": {set: [["5", "yes: asked for"]]}}
```

The habit to keep: when a page doesn't answer your question, check `man -f NAME` for the same name in another section.

The wrong section fails quietly. The page that opens is a real, correct page, just about a different thing, so nothing tells you that you are in the wrong place. The only sign is that the page never mentions what you came for, as the command's page for passwd never lists the seven fields.

```quiz
question: "man crontab shows how to run the crontab command, but you want the format of the lines inside a crontab file. What do you try?"
choices:
  - text: "man -f crontab, then man 5 crontab if a section 5 page is listed"
    correct: true
    why: "File formats live in section 5; man without a number opens section 1 first."
  - text: "Scroll further down the same page"
    why: "Each page covers one thing; the command's page may only point at the format in SEE ALSO."
  - text: "crontab --help"
    why: "--help summarizes the command's options, not the file format."
```

```quiz
question: "A SYNOPSIS says: tar -x [-f ARCHIVE] [OPTIONS] [MEMBER...]. Which call fits it?"
choices:
  - text: "tar -x -f backup.tar site/index.html site/style.css"
    correct: true
    why: "-x is required, -f ARCHIVE is optional and given, and MEMBER... allows one or more names."
  - text: "tar -f backup.tar"
    why: "-x is not in brackets, so it is required on this line."
  - text: "tar -x [-f backup.tar]"
    why: "The brackets are notation for the reader; you never type them."
```

<details class="deeper"><summary>Going deeper: where the section numbers came from</summary>

**Section numbers.** The section numbers come from Research Unix, the editions made at Bell Labs; System V, a later commercial Unix, ordered its sections differently ([Wikipedia, "man page"](https://en.wikipedia.org/wiki/Man_page), citing the Eighth Edition manuals).

</details>

## Part 2 — Searching, and the longer manuals

### The idea

Often you don't know the command's name yet: "which program converts tabs to spaces?" Every page's `NAME` line is a one-line description. A program called `mandb` collects all of them, ahead of time, into an index file (`/var/cache/man/index.db`). `man -k` (the same as the command `apropos`) searches that index, names and descriptions, for a word. It never opens the pages themselves.

### See it

The first line shows the first five matches for "compress" (`head -5` keeps the first five lines). The second counts every match (`wc -l` counts lines):

```bash on:srv1
man -k compress | head -5
man -k compress | wc -l
```

```text
bunzip2 (1)          - a block-sorting file compressor, v1.0.8
bzcat (1)            - decompresses files to stdout
bzcmp (1)            - compare bzip2 compressed files
bzdiff (1)           - compare bzip2 compressed files
bzegrep (1)          - search possibly bzip2 compressed files for a regular e...
53
```

Each line has the same shape as `man -f`'s: name, section, description. 53 matches is a lot, and there are two ways to narrow them:

- `-s 8` limits the search to one section, here section 8.
- The word is a regular expression, a search pattern (lab `shell-text-regex`). So `man -k '^user'` finds only names and descriptions that start with "user".

Remember what is searched: only the `NAME` line. A word that appears only deep inside a page is not found.

That is the trade-off of the index. Searching one prepared line per page means man -k answers without opening a single page, and the result is a short list of one-line summaries you can scan. The cost is that it finds only what the page's author put in that one line, in the words they chose. When a search finds nothing, try the word the author would have used: a synonym, a shorter form, or the name of the thing rather than the task.

```show
title: "man -k searches one line per page"
text: "Step through man -k compress: it searches each page's one-line summary (its NAME line), never the page itself."
simplifies: "The NAME lines live in an index that mandb builds ahead of time; its layout is left out."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "shell-environment-docs, man-db 2.13.1 on pyite/linux, fresh run Dec 19"}
simulate:
  - caption: "Each line is one page's summary line (NAME): name, section, description. Every one of them has compress somewhere in it."
    run:
      cmd: man -k compress | head -5
      out: |
        bunzip2 (1)          - a block-sorting file compressor, v1.0.8
        bzcat (1)            - decompresses files to stdout
        bzcmp (1)            - compare bzip2 compressed files
        bzdiff (1)           - compare bzip2 compressed files
        bzegrep (1)          - search possibly bzip2 compressed files for a regular e...
      hl: {compress: info}
  - caption: "53 pages match: a lot to read."
    run: {cmd: man -k compress | wc -l, out: "53", hl: {"53": warn}}
  - caption: "tar's page talks about compression many times, but its summary line doesn't use the word. So man -k compress never lists tar."
    run:
      cmd: man -f tar; man -k compress | grep -c '^tar '
      out: |
        tar (1)              - an archiving utility
        0
      hl: {"an archiving utility": warn, "0": bad}
  - caption: "-s 8 limits the search to section 8, the administration commands: one page is left."
    run:
      cmd: man -k -s 8 compress
      out: "logrotate (8)        - rotates, compresses, and mails system logs"
      hl: {compresses: ok}
```

**Predict.** Which word from the question "which command converts tabs to spaces?" would you hand to `man -k`, and how many matches do you expect?

**Task 2.** Use `man -k` to find the command that converts tabs to spaces, and write its name into `/root/answers/tabs-command`. In the command, replace `WORD` with your search word before you press Enter.

```bash on:srv1
man -k WORD
```

Type your answer line yourself, your answer in place of `COMMAND`: `echo COMMAND > /root/answers/tabs-command`

### What happened

`man -k tabs` returns three lines: `expand (1) - convert tabs to spaces`, its opposite `unexpand`, and `tabs`, which sets the terminal's tab stops. So the answer is `expand`. A short, specific word beats a long one; `man -k spaces` would work too.

### The longer manuals: info and /usr/share/doc

Sometimes the man page is only a summary. GNU tools keep their full manual in **info** format, split into nodes, the linked pages from the table in Concepts. The `info` viewer takes over the screen like `less`, with its own keys:

- `n` next node, `p` previous node, `u` up a level;
- `Enter` follows a link, `l` goes back;
- `q` quits.

Wikipedia's article on man pages calls Info an early and simple hypertext system: a manual split into nodes joined by links. What it buys over a man page is length and structure, a book with chapters; what it costs is a second reader with its own keys.

This server has info manuals for coreutils, find, grep, sed, gzip, diffutils and nano (`ls /usr/share/info` lists them). The first line below opens the coreutils manual at its node about running `ls`. The second, `info -w`, only prints where the manual for `tar` is. Press `q` to leave the manual before you run the second:

```bash on:srv1
info coreutils 'ls invocation'
```

```bash on:srv1
info -w tar
```

```text
*manpages*
```

That is the second line's answer, and it means there is no info manual for `tar` here: `info tar` would just show the man page. The reason is in the third place to look, the package's own folder in `/usr/share/doc`. There Debian puts each package's read-me, change log and `copyright` file (the license). The second line opens one read-me in `less`:

```bash on:srv1
ls /usr/share/doc/tar
less /usr/share/doc/tar/README.Debian
```

```text
AUTHORS  README.Debian	changelog.1.gz	     changelog.gz
NEWS.gz  THANKS.gz	changelog.Debian.gz  copyright
```

`README.Debian` explains the gap. The `tar` developers prefer to document in info format, but Debian considers that manual's license non-free. So it is in the `tar-doc` package in Debian's non-free archive, which isn't installed, and online at gnu.org. Files ending in `.gz` are compressed: read them with `zless` or `zcat` instead of `less` or `cat`.

```quiz
question: "man -k firewall finds nothing on a server, but you know nft is installed. Why might that be?"
choices:
  - text: "man -k searches only each page's NAME line, and nft's may not contain the word firewall"
    correct: true
    why: "The index holds one description line per page; words inside the page aren't searched."
  - text: "man -k only searches section 1"
    why: "Without -s it searches every section; with -s you limit it."
  - text: "Programs installed by a package never have man pages"
    why: "Most Debian packages ship one; man -w nft would show where it is."
```

<details class="deeper"><summary>Going deeper: where Texinfo and Info came from</summary>

**Texinfo and Info.** Texinfo, the source format these manuals are written in, was created by Richard M. Stallman, and Robert Chassell helped him write the first translator to Info, in Emacs Lisp ([Wikipedia, "Texinfo"](https://en.wikipedia.org/wiki/Texinfo), citing the Texinfo manual's own history). Wikipedia quotes Stallman's report in GNU's Bulletin, which it dates to February 1986, of a compatible pair of programs for converting Texinfo documentation.

</details>

## Part 3 — Commands with no program: builtins

### The idea

Try `man cd`:

```bash on:srv1
man cd
```

```text
No manual entry for cd
```

`cd` isn't a program on disk. It is a **builtin**, a command `bash` runs inside itself. It has to be. Every running program is a **process**, and each process has its own current directory. When the shell starts a program, that program runs as a separate **child process**. If `cd` were a program, it would change the child's directory and exit, and your shell would stay where it was. The bash manual says builtins exist for exactly this, things "impossible or inconvenient to obtain with separate utilities".

Unix's authors learned this the hard way. Once the shell began to start each command as a child process, the change-directory command stopped working: it moved only the child, which then exited. The fix was to run it inside the shell ([Ritchie, 1979](https://www.read.seas.harvard.edu/~kohler/class/aosref/ritchie84evolution.pdf)); `shell-primer` tells the story. bash's cd is a builtin for the same reason.

### How you tell

`type` asks the shell how it would run a name. The answer is one of five kinds:

- an **alias**: a short name `bash` swaps for longer text before running the line (lab `shell-environment-startup-files` makes one);
- a **keyword**: part of bash's grammar, such as `if` or `time`;
- a **function**: a named group of commands defined inside the shell (also in `shell-environment-startup-files`);
- a **builtin**;
- a **file** on disk, a program found in the folders listed in `PATH` (lab `shell-environment-variables`).

`-a` lists every match, not only the one that runs, and `-t` prints just the kind:

```bash on:srv1
type cd ls time
type -a pwd
```

```text
cd is a shell builtin
ls is /usr/bin/ls
time is a shell keyword
pwd is a shell builtin
pwd is /usr/bin/pwd
pwd is /bin/pwd
```

The first three lines answer `type cd ls time`, one name per line. If you have already run `ls` in this terminal, `type` says `ls is hashed (/usr/bin/ls)` instead: the shell remembered where it found it (lab `shell-environment-variables`).

The last three lines answer `type -a pwd`. `pwd` (print working directory) is both a builtin and a program from coreutils. The program appears twice because `/bin` is a link to `/usr/bin` (lab `shell-files-links`): a second name for the same folder. The builtin wins, and the two behave differently in a linked folder:

- `man pwd` documents the program, which says "If no option is specified, -P is assumed": it resolves links and prints the real folder.
- The builtin's default is `-L`: it keeps the path you typed.

See the difference. This moves you into `/bin`; `cd` on its own takes you back home afterwards:

```bash on:srv1
cd /bin
pwd
/usr/bin/pwd
help pwd | head -2
```

```text
/bin
/usr/bin
pwd: pwd [-LP]
    Print the name of the current working directory.
```

Line by line: the builtin `pwd` printed `/bin`, the path you typed. The program `/usr/bin/pwd`, run by its full path, followed the link and printed `/usr/bin`. The last two lines are the top of `help pwd`, the builtin's own documentation, with its own synopsis.

`help` is the builtins' own manual: `help` alone lists them all, and `help NAME` shows one. `which` can't help here: it is a separate program that only searches the folders of `PATH`, so `which cd` prints nothing.

```show
title: "What type checks, in order"
text: "Step through bash deciding what the word pwd means when it's the first word of a command."
simplifies: "Aliases and keywords are found while bash reads the line, before the search for a command; the hash table is only used for files."
scene:
  - {type: terminal, host: "root@srv1: ~", prompt: "#", from: "shell-environment-docs, bash 5.2.37 on pyite/linux, fresh run Dec 19"}
  - type: lanes
    lanes: [{pwd: pwd}]
    slots: [{alias: "shortcut (alias)"}, {keyword: "grammar word (keyword)"}, {func: function}, {builtin: "inside bash (builtin)"}, {hash: "remembered (hash)"}, {path: PATH folders}]
simulate:
  - caption: "First, is pwd a shortcut someone defined (an alias)? No: type -a lists aliases too, and its answer in the last step has none."
    pins: {now: alias}
    mark: {pwd.alias: {text: "no", tone: muted}}
  - caption: "pwd isn't part of bash's grammar like if or time, and no function called pwd has been defined."
    pins: {now: func}
    mark: {pwd.keyword: {text: "no", tone: muted}, pwd.func: {text: "no", tone: muted}}
  - caption: "bash has its own pwd built in (a builtin). type -t prints just the kind of the one that runs: builtin. bash runs it inside itself, with no new process."
    run: {cmd: type -t pwd, out: "builtin", hl: {builtin: ok}}
    pins: {now: builtin}
    mark: {pwd.builtin: {text: "runs", tone: ok}}
  - caption: "type -a keeps looking and lists every match. The search never needs bash's list of remembered paths (the hash table) or PATH for pwd, but type -a walks PATH too and finds the program twice: /bin is a link to /usr/bin."
    run:
      cmd: type -a pwd
      out: |
        pwd is a shell builtin
        pwd is /usr/bin/pwd
        pwd is /bin/pwd
      hl: {"pwd is a shell builtin": ok, "pwd is /usr/bin/pwd": info, "pwd is /bin/pwd": info}
    pins: {now: path}
    mark: {pwd.hash: {text: "not used", tone: muted}, pwd.path: {text: "/usr/bin/pwd, /bin/pwd", tone: info}}
```

**Predict.** A script uses `read` to wait for an answer, and you want it to give up after a few seconds. Will `man read` explain `read`'s options on this server?

**Task 3.** Find out what kind of command `read` is, read its documentation, and write the option that makes it time out into `/root/answers/read-timeout`. Run the lines one at a time (`man` opens a page you close with `q`):

```bash on:srv1
type read
man read
help read
```

Type your answer line yourself, your answer in place of `OPTION`: `echo OPTION > /root/answers/read-timeout`

### What happened

`type read` says `read is a shell builtin`, and `man read` answers `No manual entry for read`. On a system with `manpages-dev` installed, `man read` would open `read(2)` instead: the kernel's system call for reading data, a different thing with the same name. `help read` documents the builtin:

```text
      -t timeout	time out and return failure if a complete line of
    		input is not read within TIMEOUT seconds.  The value of the
    		TMOUT variable is the default timeout.
```

So `-t` is the option. `echo -t` writes it fine, because bash's `echo` only treats `-n`, `-e` and `-E` as its own options; `help echo` says so. The full list of builtins, and every detail of them, is in the bash manual's "Shell Builtin Commands". On `srv1` the same text is in `man bash`, under `SHELL BUILTIN COMMANDS`.

```quiz
question: "Why must cd be a builtin rather than a program in /usr/bin?"
choices:
  - text: "A program runs as a child process, and changing a child's directory doesn't change the shell's"
    correct: true
    why: "Each process has its own current directory; only the shell itself can change its own."
  - text: "Builtins are faster, and cd is used often"
    why: "Speed is a bonus for some builtins, but cd can't work as a program at all."
  - text: "/usr/bin may not be mounted when the shell starts"
    why: "On this server /bin is just a link to /usr/bin; the reason is the process boundary."
```

```quiz
question: "type -a pwd lists a builtin and /usr/bin/pwd. Which one does man pwd describe?"
choices:
  - text: "The program /usr/bin/pwd from coreutils"
    correct: true
    why: "Manual pages document programs and files; the builtin is described by help pwd, and its default differs (-L against -P)."
  - text: "The builtin, because it is the one that runs"
    why: "man knows nothing about the running shell; it opens pwd(1), the coreutils page."
  - text: "Both, because they behave the same"
    why: "In /bin they print different paths, /bin against /usr/bin."
```

## Summary

- The documentation on a server describes the versions installed there. You can look in the manual pages, the info manuals, each package's own folder and the shell's help.
- The manual is split into numbered sections, so one name can have several pages. Without a number you get the first section that has the name, which is a real page but perhaps not the one you need.
- You found the format of the password file in section 5, where the manual keeps file formats, and counted the fields.
- In a synopsis, square brackets mean optional, three dots mean repeatable, and a vertical bar means one or the other.
- A keyword search looks only at each page's one-line description. You found a command by the word its author used there.
- Some commands are builtins, which the shell runs inside itself. Changing directory has to be one, because a child process can't change its parent's directory.
- type says how the shell would run a name, and help documents the builtins. You used both to find an option that the manual pages on this server don't describe.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Manual page | One page of documentation for a command, file format or concept | Where the answers live |
| Section | A numbered part of the manual, such as 1 for commands and 5 for file formats | The manual is split into sections |
| Synopsis | The heading that shows how to call a command | A page has fixed headings |
| Pager | A program that shows long text one screen at a time | A page has fixed headings |
| Keyword search | A search of the index of names and one-line descriptions, with man -k | Part 2 |
| Info manual | A longer GNU manual split into linked nodes | Part 2 |
| Node | One of the linked pages of an info manual | Part 2 |
| Builtin | A command that bash runs inside itself | Part 3 |
| Child process | The separate process in which a program runs when the shell starts it | Part 3 |
| Keyword (shell) | A word that is part of bash's grammar, such as if | Part 3 |

## Verify

```console
labctl check shell-environment-docs
```

The **Checks** panel runs the same checks.

## Security lens

- Documentation from a search engine may describe another version, or be a page written to mislead; the pages on the server match what is installed. Prefer `man`, `info` and `/usr/share/doc`, and the project's own site.
- `type -a NAME` shows every command a name could mean. Suppose an attacker can define a function or alias called `sudo` (the command that runs another command as root) or `ls` in your shell. Then that word does what the attacker chose, and `type` reveals it (lab `shell-environment-startup-files` shows where such definitions come from).
- `which` only searches `PATH`, so it can name a file that isn't what actually runs. Trust `type`, which asks the shell itself.
- A man page is a claim, not a guarantee. The early manual's authors kept BUGS notes as a reminder of what still needed work (McIlroy, §1.2), and a page may still list known faults and limits under headings such as BUGS or NOTES. Read them before you rely on an option for anything that matters.
- `/usr/share/doc/PACKAGE/copyright` states each package's license, which matters before you copy a tool onto other machines.

## Further consideration

1. `man -k` only finds what `mandb` indexed. How would you make a manual page you wrote for your own script in `/usr/local/share/man/man1` show up in `man -k`?
2. Builtins such as `echo` and `printf` also exist as programs. Why might a script behave differently under `sh` (dash on Debian) than under `bash`, even when both call `echo`?
3. McIlroy says the first Unix manual deliberately had no grouping of commands by topic, only sections in alphabetical order. What do man -k and SEE ALSO give you that a manual grouped by topic would, and what can neither of them find?

## Reference

- [man(1)](https://man7.org/linux/man-pages/man1/man.1.html): the section numbers, the SYNOPSIS conventions, `-f`, `-k`, `-w` (Concepts, Part 1)
- [man-pages(7)](https://man7.org/linux/man-pages/man7/man-pages.7.html): the standard headings of a page (Concepts)
- [manpath(5)](https://man7.org/linux/man-pages/man5/manpath.5.html): `/etc/manpath.config` and its `SECTION` search order (Concepts, Part 1 card)
- [passwd(5)](https://man7.org/linux/man-pages/man5/passwd.5.html) and [passwd(1)](https://man7.org/linux/man-pages/man1/passwd.1.html): the file format against the command (Part 1)
- [apropos(1)](https://man7.org/linux/man-pages/man1/apropos.1.html), [whatis(1)](https://man7.org/linux/man-pages/man1/whatis.1.html) and [mandb(8)](https://man7.org/linux/man-pages/man8/mandb.8.html): searching the index of NAME lines, and how it is built (Part 2)
- [less(1)](https://man7.org/linux/man-pages/man1/less.1.html): searching and moving in the pager (Concepts)
- [GNU Texinfo manual, "Stand-alone Info"](https://www.gnu.org/software/texinfo/manual/info-stnd/info-stnd.html): moving between info nodes, and `info -w` (Part 2)
- [Debian Policy Manual, §12.3 and §12.5](https://www.debian.org/doc/debian-policy/ch-docs.html): `/usr/share/doc/PACKAGE` and the `copyright` file (Part 2)
- [GNU Bash manual, "Shell Builtin Commands"](https://www.gnu.org/software/bash/manual/html_node/Shell-Builtin-Commands.html) and ["Bash Builtins"](https://www.gnu.org/software/bash/manual/html_node/Bash-Builtins.html): why builtins exist, `type`, `help`, `read -t`, `enable` (Part 3)
- [GNU Coreutils manual, `pwd` invocation](https://www.gnu.org/software/coreutils/manual/html_node/pwd-invocation.html): the program's `-L` and `-P` (Part 3)
- [M. Douglas McIlroy, "A Research UNIX Reader: Annotated Excerpts from the Programmer's Manual, 1971-1986"](https://mcilroy.cs.dartmouth.edu/reader.pdf), §1.2 "The Manual": Ritchie's first man page, its terse style and its cost to beginners, the deliberate absence of logical grouping, and the BUGS notes (Concepts, Security lens, Further consideration, Introduction)
- [Wikipedia, "Man page"](https://en.wikipedia.org/wiki/Man_page), citing the Research Unix Eighth Edition and System V Release 4 manuals: the section numbering of Research Unix, and System V's different order; also its description of Info as an early, simple hypertext system (Part 2, Part 1 Going deeper)
- [Wikipedia, "Texinfo"](https://en.wikipedia.org/wiki/Texinfo), citing the GNU Texinfo manual's "History" and GNU's Bulletin vol. 1 no. 1 (February 1986): Texinfo created by Richard M. Stallman, Robert Chassell's help with the first Info translator, and the 1986 report of a working pair of converters (Part 2 Going deeper)
- [Dennis M. Ritchie, "The Evolution of the Unix Time-sharing System"](https://www.read.seas.harvard.edu/~kohler/class/aosref/ritchie84evolution.pdf), first presented in Sydney, September 1979: chdir broken by the arrival of fork, and made a command run inside the shell (Part 3)
