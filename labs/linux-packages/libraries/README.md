# Shared libraries and the dynamic linker

## Introduction

**What a shared library is, and the problem it solves.** Most programs on a Linux server don't carry all of their own code. Code that many programs need, such as the C library or a parser for JavaScript Object Notation (JSON), sits in a **shared library**, one file that every program uses. `pkg-primer` tells why distributions work this way: one security fix to the library fixes every program that loads it. The price is that a program can't start on its own. Each time it starts, something has to find the right library files and join them to it. On Linux that is the **dynamic linker**, and when it can't find a library, the program doesn't start at all.

**Where it came from.** Early Linux used a program format that wasn't designed for sharing. Every
shared library had to sit at one fixed address in memory, the same for everybody, so somebody had to hand
out address ranges centrally and make sure no two libraries overlapped. Calls were very fast, but a
collision was a disaster and the address space broke into fragments.

Linux switched early to the format
used today, whose libraries can be loaded at any address
([Drepper, 2011, §1.1](https://www.akkadia.org/drepper/dsohowto.pdf)). The work moved from a human
registry to a program that runs at every start. This lesson's reading: that is the dynamic linker's reason to exist.

The format itself, the Executable and Linkable Format (ELF), was first published with Unix System
V Release 4 ([Wikipedia, ELF](https://en.wikipedia.org/wiki/Executable_and_Linkable_Format)).

**Where this lab fits.** In the package labs before it (`pkg-debian-dpkg`, `pkg-rpm-rpm`), dpkg and rpm kept track of library files like any others. This lab, the last hands-on one before the readings `pkg-reading-flatpak` and `pkg-reading-language-packages`, shows how a program finds them when it starts. `pkg-troubleshooting` comes at the end of the module.

## Before you start

- `pkg-primer`: what a package is, and why distributions share libraries instead of bundling them.
- `pkg-debian-dpkg`: `dpkg -L`, `dpkg -S` and what dpkg records about files (helpful, not required).
- Everyday shell use: a pipe, sending output to a file, and what a symbolic link is.
- shell-environment-variables: how a program inherits its environment (helpful for Part 3, which recalls the main point).

## Scenario

Acme, a vendor, installed its query tool on `srv1` by hand. There is no package, only files copied under
`/opt/acme`. The tool reads JavaScript Object Notation (JSON) documents, and today it doesn't start at all.

You will do three things:

1. Find out what the tool is missing.
2. Make the vendor's library folder known to the whole system, the way a package would.
3. Run Acme's beta next to the release, with the beta's own copy of the libraries, without disturbing
   anything else on the server.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, arm64) | the server you administer | `eth0`, the lab's management link only; this lab sends no traffic |

| Path | What the vendor put there |
|---|---|
| `/opt/acme/bin/acme-query` | the release of the tool |
| `/opt/acme/lib/` | its two libraries, `libjq.so.1.0.4` and `libonig.so.5.4.0`, and nothing else |
| `/opt/acme-beta/bin/acme-query` | the beta of the next version |
| `/opt/acme-beta/lib/` | the beta's own copy of the libraries, with the short links next to them |

> **What's real here.** `srv1` is a container on the lab's virtual machine, sharing its kernel. That
> doesn't change anything in this lab: the kernel only starts each program, and finding and loading
> libraries is done by ordinary programs on `srv1` (`ld.so`, `ldconfig`), the real Debian 13 ones. Three
> things are staged for the story:
>
> - **Acme is not a real vendor.** "`acme-query`" is Debian's own `jq` program, the JSON query tool, under
>   another name, and its two libraries are Debian's `libjq` and `libonig` files. The lab's start-up script
>   copied them under `/opt/acme` when the lab started. That is why `acme-query` takes `jq`'s arguments.
> - **The beta is the same program.** `/opt/acme-beta` holds identical copies of the same files. Only the
>   folder differs, which is all this lab needs: the point of Part 3 is *which folder* the libraries come
>   from, and the trace shows that by path.
> - **Nothing is downloaded.** PYITE runs without Internet access. The Debian package files you open in
>   Part 2 (`/opt/pyite/pkg/debian/`) were put into the lab's image when it was built, as a local stand-in
>   for a Debian mirror.

## Concepts for this lab

### Shared libraries

A **shared library** is code that many programs use, kept in one file of its own. Examples are the C
library `libc.so.6`, a compression library or a JSON parser. A program built against a shared library
doesn't contain that code. It contains a note instead: "I need `libjq.so.1`". The library is joined to the
program each time the program starts.

The gain: one file on disk serves every program, and a security fix to it fixes all of them at once
(`pkg-primer`, "Distribution packages against Flatpak", tells that side of the story).

The price: the program can't start on its own. Every time it starts, before its own code runs, something
has to find the right library file, load it, and connect the program's calls to it. That something is the
**dynamic linker**.

### The dynamic linker, ld.so

On Linux, programs are files in the **Executable and Linkable Format (ELF)**. A program that uses shared
libraries is called *dynamically linked*. It names a helper program, its **interpreter**, and the kernel
starts that helper first. On `srv1` the helper is `/lib/ld-linux-aarch64.so.1`, called `ld.so` for short.
In the words of its manual, ld.so "finds and loads the shared objects (shared libraries) needed by a
program, prepare[s] the program to run, and then run[s] it" (ld.so(8)).

Why doesn't the kernel do this work itself? When the kernel has mapped a dynamically linked program into
memory, the program isn't complete: its libraries aren't there yet, so there is nothing the kernel could
safely jump to. It loads the helper as well and lets that finish the job. Which helper is not built into
the kernel. The program names it, in a field of its own
([Drepper, 2011](https://www.akkadia.org/drepper/dsohowto.pdf)).

So the lookup rules live in a program the kernel
doesn't hardcode, which is why it can be swapped without touching the kernel (the lesson's inference).

The `file` command reads the start of a file and says what kind it is. For a program, that includes its
interpreter:

```bash on:srv1
file /opt/acme/bin/acme-query
```

```text
/opt/acme/bin/acme-query: ELF 64-bit LSB pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, interpreter /lib/ld-linux-aarch64.so.1, BuildID[sha1]=93a13a689f8050ef71e6a8c5fa0e3cc6869ba5ea, for GNU/Linux 3.7.0, stripped
```

Two fields matter in this lab. `dynamically linked` says the program needs shared libraries, and
`interpreter /lib/ld-linux-aarch64.so.1` names the ld.so that will load them. `ELF 64-bit` and `ARM aarch64`
say it is a 64-bit ELF program for the arm64 processor `srv1` runs on. The rest of the line isn't used here.

How does ld.so know what to load? Every ELF program carries a list, its **dynamic section**. Each `NEEDED`
entry in that list is the name of one library the program needs. A library has a dynamic section too, with
its own `NEEDED` entries. So the libraries form a tree: the program needs `libjq.so.1`, and `libjq.so.1`
needs `libonig.so.5`. ld.so loads the whole tree.

### Three names for one library

A library file usually has three names, and each one has a job:

| Name | Example | Who uses it |
|---|---|---|
| **real name** | `libjq.so.1.0.4` | the file itself, with the full version |
| **soname** (shared object name) | `libjq.so.1` | ld.so at run time: it is what `NEEDED` says |
| **linker name** | `libjq.so` | the build linker `ld`, when a developer compiles with `-ljq` |

The soname is the one that matters at run time. It is written inside the library, in its `SONAME` entry.
When a program is built against a library, the library's soname is copied into the program's `NEEDED`
list. That is how the program's note, "I need `libjq.so.1`", gets there.

The number in the soname changes only when the library changes in a way that breaks programs built against
the old one. Adding new functions doesn't change it (Debian Policy §8.1). So the soname is a promise: any
`libjq.so.1` will do for a program that asks for `libjq.so.1`, whether the real file is version 1.0.4 or a
later 1.x.

Think about what would happen without that number. A library drops a function, you upgrade it, and every
program that used the function breaks in the same minute. With the number, the changed library gets a new
name, and the old and the new can be installed side by side while programs move over one by one. Debian
Policy calls the practice "vital to allowing clean upgrades", because otherwise every affected package
would have to be upgraded simultaneously
([Debian Policy §8.1](https://www.debian.org/doc/debian-policy/ch-sharedlibs.html#run-time-shared-libraries)).

The cost is that it relies on people. Nothing forces a library's authors to notice that a change breaks
programs. If they forget to raise the number, the promise is false, and ld.so has no way to tell.

<details class="deeper"><summary>Going deeper: finer than one number per library</summary>

A single number for a whole library is a blunt tool. Drepper calls it the oldest and coarsest method: one
incompatible change to one function means a new name for everything, and a program can end up loading two
versions of the same library through two of its dependencies, with results that "can be catastrophic".

Sun developed a finer method for Solaris, attaching a version to each function name inside the library.
Linux extended it, so that one library file can hold an old and a new version of the same function, and
each program gets the one it was built with
([Drepper, 2011, §3.3](https://www.akkadia.org/drepper/dsohowto.pdf)). That is how a library can keep one
soname for many years and still change.

</details>

Usually only the real name is a file. The soname is a symbolic link (a shortcut) to the real file, and the
linker name is a link to the soname. ldconfig(8) shows the pattern `libfoo.so -> libfoo.so.1 ->
libfoo.so.1.12`. On Debian, the linker name comes only in the library's `-dev` package, because only
building needs it (Debian Policy §8.4).

### The tools in this lab

| Tool | Question it answers |
|---|---|
| `ldd PROGRAM` | Which libraries does it need, and which file would each one come from? |
| `readelf -d FILE` | What does this file's dynamic section say: `NEEDED`, `SONAME`, any search paths? |
| `ldconfig` | Make the soname links and rebuild the linker's cache from `/etc/ld.so.conf` |
| `ldconfig -p` | What does the cache hold? |
| `LD_DEBUG=libs PROGRAM` | Run it, and print each place ld.so searched |
| `LD_LIBRARY_PATH=DIR PROGRAM` | Run it with one more folder, searched before the cache |

Each one is introduced, with its options, in the Part that first uses it. The manual pages are on `srv1`:
`man 8 ld.so`, `man 1 ldd`, `man 8 ldconfig`.

## Part 1 — A program that can't find its library

### The idea

When a library is missing, the program never gets to run: ld.so stops before the program's first line. That
makes the error look strange at first, because the message comes from the program's name but the program
itself never said anything. Learning to read that one line, and the list `ldd` prints, is most of the
diagnosis.

### How it works

ld.so goes through the `NEEDED` names one at a time. For each name it searches a list of places (Part 2) for
a file of exactly that name. If one is missing, it prints "error while loading shared libraries", names the
library, and exits. `ldd` asks ld.so to do the same search without running the program: it starts ld.so with
the environment variable `LD_TRACE_LOADED_OBJECTS=1`, and ld.so prints each library and where it found it
instead of starting the program (ldd(1)).

```show
title: "acme-query starts, and stops before its own code"
text: "Step through the error, and what ldd and readelf say about it."
simplifies: "Output trimmed to the lines that matter; the long error line is broken in two. Memory addresses and the vdso line are left out of ldd's list."
scene: {type: terminal, host: "root@srv1", prompt: "#", from: "pkg-libraries, ld.so and ldd from glibc on Debian 13 arm64 (this workbook's output)"}
simulate:
  - caption: "The user's command. ld.so, started first by the kernel, can't find libjq.so.1 and stops; acme-query's own code never runs."
    run:
      cmd: "echo '{\"host\": \"srv1\"}' | /opt/acme/bin/acme-query .host"
      out: |
        /opt/acme/bin/acme-query: error while loading shared libraries: libjq.so.1:
         cannot open shared object file: No such file or directory
      hl: {"error while loading shared libraries": bad, "libjq.so.1": warn}
  - caption: "The exit status is ld.so's: it gave up with 127."
    run: {cmd: 'echo "exit status: $?"', out: "exit status: 127", hl: {"127": bad}}
  - caption: "ldd only traces, so it lists every library: libc.so.6 is found, libjq.so.1 is not."
    run:
      cmd: ldd /opt/acme/bin/acme-query
      out: |
        	libjq.so.1 => not found
        	libc.so.6 => /lib/aarch64-linux-gnu/libc.so.6
        	/lib/ld-linux-aarch64.so.1
      hl: {"not found": bad}
  - caption: "The names come from the program's dynamic section: three NEEDED entries, and no RPATH or RUNPATH."
    run:
      cmd: "readelf -d /opt/acme/bin/acme-query | grep -E 'NEEDED|SONAME|RPATH|RUNPATH'"
      out: |
         0x0000000000000001 (NEEDED)             Shared library: [libjq.so.1]
         0x0000000000000001 (NEEDED)             Shared library: [libc.so.6]
         0x0000000000000001 (NEEDED)             Shared library: [ld-linux-aarch64.so.1]
      hl: {"[libjq.so.1]": warn}
  - caption: "The library is there, but only under its full real name. No file is called libjq.so.1."
    run:
      cmd: ls -l /opt/acme/lib
      out: |
        total 992
        -rw-r--r-- 1 root root 395352 Dec 16 05:24 libjq.so.1.0.4
        -rw-r--r-- 1 root root 617736 Dec 16 05:24 libonig.so.5.4.0
      hl: {"libjq.so.1.0.4": info}
```

Try the tool the way a user would. Because `acme-query` is `jq` underneath (see "What's real here"), it
takes a JSON document on its input and a *filter* that says what to print from it:

```bash on:srv1
echo '{"host": "srv1"}' | /opt/acme/bin/acme-query .host
echo "exit status: $?"
```

- `echo '{"host": "srv1"}'` prints a one-line JSON document, and `|` hands it to the tool's input.
- `.host` is the filter: "print the value of the field `host`". If the tool ran, it would print `"srv1"`
  (jq manual, "Object Identifier-Index").
- `$?` is the exit status of the command before it (bash(1), "Special Parameters"). 0 means success; any
  other number is a failure.

```text
/opt/acme/bin/acme-query: error while loading shared libraries: libjq.so.1: cannot open shared object file: No such file or directory
exit status: 127
```

Read the error line from the right:

| Part of the line | What it tells you |
|---|---|
| `No such file or directory` | the system call that failed: there was no file to open |
| `cannot open shared object file` | what ld.so was trying to do: open a library |
| `libjq.so.1` | the name ld.so looked for: the soname from `NEEDED`, not a file name you have to guess |
| `error while loading shared libraries` | the stage: loading, before the program's own code |
| `/opt/acme/bin/acme-query:` | the program being started; the message is ld.so's, printed under the program's name |

The exit status 127 comes from ld.so, which gave up, not from the program.

**Predict.** `/opt/acme/lib/` holds `libjq.so.1.0.4` and `libonig.so.5.4.0`. How many lines will `ldd` mark
"not found"?

**Task 1.** Find out which library `acme-query` can't find and write its name, exactly as `ldd` prints it and
nothing else, into `/root/answers/missing`. Look at the dynamic sections too, to see where the names come
from. The check reads the file.

What each line does:

| Line | What it does |
|---|---|
| `ldd /opt/acme/bin/acme-query` | lists every library the program needs and the file each one would come from |
| `readelf -d … \| grep -E 'NEEDED\|SONAME\|RPATH\|RUNPATH'` | `readelf -d` prints the file's dynamic section; `grep -E` keeps only the lines with one of the four words (`-E` lets `\|` mean "or") |
| `ls -l /opt/acme/lib` | lists the vendor's library folder with sizes and link targets |
| `readelf -d /opt/acme/lib/libjq.so.1.0.4 \| grep -E 'NEEDED\|SONAME'` | the same for the library: what it needs, and the soname written inside it |
| `ldd … \| awk '/not found/ {print $1}' > /root/answers/missing` | `awk` picks the lines that contain `not found` and prints their first word, the library's name; `>` writes that into the answer file |
| `cat /root/answers/missing` | shows what you wrote |

```bash on:srv1
ldd /opt/acme/bin/acme-query
readelf -d /opt/acme/bin/acme-query | grep -E 'NEEDED|SONAME|RPATH|RUNPATH'
ls -l /opt/acme/lib
readelf -d /opt/acme/lib/libjq.so.1.0.4 | grep -E 'NEEDED|SONAME'
ldd /opt/acme/bin/acme-query | awk '/not found/ {print $1}' > /root/answers/missing
cat /root/answers/missing
```

```text
	linux-vdso.so.1 (0x0000e3e993035000)
	libjq.so.1 => not found
	libc.so.6 => /lib/aarch64-linux-gnu/libc.so.6 (0x0000e3e992e00000)
	/lib/ld-linux-aarch64.so.1 (0x0000e3e992ff0000)
 0x0000000000000001 (NEEDED)             Shared library: [libjq.so.1]
 0x0000000000000001 (NEEDED)             Shared library: [libc.so.6]
 0x0000000000000001 (NEEDED)             Shared library: [ld-linux-aarch64.so.1]
total 992
-rw-r--r-- 1 root root 395352 Dec 16 05:24 libjq.so.1.0.4
-rw-r--r-- 1 root root 617736 Dec 16 05:24 libonig.so.5.4.0
 0x0000000000000001 (NEEDED)             Shared library: [libm.so.6]
 0x0000000000000001 (NEEDED)             Shared library: [libonig.so.5]
 0x0000000000000001 (NEEDED)             Shared library: [libc.so.6]
 0x0000000000000001 (NEEDED)             Shared library: [ld-linux-aarch64.so.1]
 0x000000000000000e (SONAME)             Library soname: [libjq.so.1]
libjq.so.1
```

How to read the output, block by block:

- **`ldd`**: one line per library, in the form `soname => file (address)`. `not found` in place of a file
  means ld.so has no file of that name in any place it searches. The last line is ld.so itself, the
  interpreter `file` showed, under its full path.
- **`readelf -d`**: one line per entry, `tag (TYPE) value`. The type in brackets is what matters: `NEEDED`
  lines are the libraries this file asks for, and the `SONAME` line is the name the library gives itself.
- **`ls -l`**: two plain files (`-rw-r--r--` at the start), each under its full real name, and no links.
  Their sizes, 395,352 and 617,736 bytes, add up to 1,013,088 bytes. `total 992` is the disk space the
  folder's files take, counted in blocks of 1,024 bytes (GNU coreutils, "What information is listed").

### What happened

Only one line says "not found", although `libonig.so.5` is just as unreachable. `ldd` lists the whole tree,
but ld.so learns that `libjq.so.1` needs `libonig.so.5` only by reading `libjq.so.1`'s dynamic section, and it
can't read a file it can't find. So a missing library can hide others behind it: fix one, run `ldd` again, and
the next one may appear.

`readelf` shows where every name came from. The program's `NEEDED` names `libjq.so.1`; the library's own
`SONAME` is `libjq.so.1` too, so the file in `/opt/acme/lib` is the right library. It is there, under its real
name. The program has no `RPATH` or `RUNPATH` entries (the `grep` found none), so it carries no folder of its
own to search.

The hexadecimal numbers in brackets in `ldd`'s output are where each library would be loaded in
memory; they change from run to run, so yours differ. `linux-vdso.so.1` has no file at all: the kernel puts it into every process
(vdso(7)).

**ldd can run code.** ldd(1) warns that in some circumstances, for example when a program names an unusual
interpreter, some versions of `ldd` may run the program to get the list, so "you should never employ ldd on an
untrusted executable". For a file you don't trust, `objdump -p FILE | grep NEEDED` (or `readelf -d`) only
reads the file. It shows the direct needs only, not the tree.

```quiz
question: "ldd lists libjq.so.1 as not found, but no line for libonig.so.5, which libjq needs. What does that tell you about libonig.so.5?"
choices:
  - text: "Nothing yet: ld.so can't read libjq's NEEDED list until it finds libjq, so libonig wasn't looked for"
    correct: true
    why: "Each library's dependencies are in that library's own dynamic section; an unfound library hides its children."
  - text: "libonig.so.5 was found, because ldd only lists the missing ones"
    why: "ldd lists every library it resolves, found or not; libonig isn't there because it was never searched for."
  - text: "acme-query doesn't need libonig.so.5"
    why: "acme-query needs it indirectly, through libjq.so.1's NEEDED entry; ldd shows it once libjq is found."
```

```quiz
question: "A colleague sends you an unknown binary and asks what libraries it needs. Which command do you run?"
choices:
  - text: "objdump -p FILE | grep NEEDED, or readelf -d FILE"
    correct: true
    why: "Both only read the file; ldd(1) warns that ldd may run code from an untrusted executable."
  - text: "ldd FILE, because it never runs the program"
    why: "ldd(1) says some versions may execute the program, for example when it names a different interpreter."
  - text: "Run the program and read the error"
    why: "That runs untrusted code, and it shows only the first missing library."
```

## Part 2 — Where ld.so looks, and how ldconfig adds a folder

### The idea

ld.so doesn't search the whole disk. It has a short, fixed list of places, tried in a fixed order, and
`/opt/acme/lib` isn't one of them. There are two ways to add a folder: tell one program (an environment
variable, Part 3), or tell the whole system, by adding the folder to the configuration that the linker's cache
is built from. A vendor's library folder that every user of the tool needs belongs in the second.

### How it works: the search order

For a `NEEDED` name with no slash in it, ld.so tries, in this order (ld.so(8), "DESCRIPTION"):

| Order | Where | Set by |
|---|---|---|
| 1 | the `DT_RPATH` folders in the binary, only if it has no `DT_RUNPATH` | whoever built it |
| 2 | `LD_LIBRARY_PATH`, unless the program runs in secure-execution mode | the environment of the program |
| 3 | the `DT_RUNPATH` folders in the binary (for its direct needs only) | whoever built it |
| 4 | the cache, `/etc/ld.so.cache` | `ldconfig` |
| 5 | the default path: `/lib`, then `/usr/lib` | built in |

What each row is:

- **`DT_RPATH` and `DT_RUNPATH`** are the `RPATH` and `RUNPATH` entries of the dynamic section. They are
  folders the program's builder wrote into the program. `readelf` showed that `acme-query` has none.
- **`LD_LIBRARY_PATH`** is an environment variable, a setting the program inherits from whoever started it.
  Part 3 uses it.
- **The cache** is a file compiled by `ldconfig`: a list of sonames and the file each one is found in. With
  it, ld.so needn't scan folders for every library of every program.
- **The default path** is built into ld.so. On Debian it starts with the *multiarch* folders, which hold
  libraries for one processor architecture: `/lib/aarch64-linux-gnu` and `/usr/lib/aarch64-linux-gnu` on
  this arm64 server. `/lib` on Debian 13 is only a link to `usr/lib`.

**Why are there two kinds of folder list inside a program, one on each side of the variable?** The first
kind came before the environment variable in the order, so a user who wanted to try another copy of a
library had no way to override it. Drepper describes the second kind as correcting "this oversight": it is
searched *after* the variable, and the first kind is deprecated
([Drepper, 2011, §3.9](https://www.akkadia.org/drepper/dsohowto.pdf)).

With the second kind, the person
running a program can overrule its builder, and the builder can still overrule the system's defaults.

You don't have to take the table on trust. Setting the variable `LD_DEBUG=libs` for one command makes ld.so
print each place it searches (ld.so(8), "ENVIRONMENT"):

```bash on:srv1
ls -ld /lib
echo '{"host": "srv1"}' | LD_DEBUG=libs /opt/acme/bin/acme-query .host
```

- `ls -ld /lib`: `-l` for the long listing, `-d` to list `/lib` itself rather than what is inside it.
- `LD_DEBUG=libs` in front of the command sets the variable for that one command only. ld.so writes its
  trace to the error output, so it appears in your terminal next to the normal error.

```text
lrwxrwxrwx 1 root root 7 Nov  8 20:20 /lib -> usr/lib
       425:	find library=libjq.so.1 [0]; searching
       425:	 search cache=/etc/ld.so.cache
       425:	 search path=/lib/aarch64-linux-gnu:/usr/lib/aarch64-linux-gnu:/lib:/usr/lib		(system search path)
       425:	  trying file=/lib/aarch64-linux-gnu/libjq.so.1
       425:	  trying file=/usr/lib/aarch64-linux-gnu/libjq.so.1
       425:	  trying file=/lib/libjq.so.1
       425:	  trying file=/usr/lib/libjq.so.1
       425:	
/opt/acme/bin/acme-query: error while loading shared libraries: libjq.so.1: cannot open shared object file: No such file or directory
```

Reading the output:

- The first line is `/lib` as a link (`l` at the start, `-> usr/lib` at the end).
- The number at the left of each trace line, `425`, is the Process Identifier (PID), the number the kernel gave
  this run of the program.
- `find library=libjq.so.1` starts the search for one name.
- `search cache=/etc/ld.so.cache` is step 4; no "trying" line follows it, because the cache has no entry.
- `search path=… (system search path)` is step 5, and each `trying file=` line is one file name ld.so tried
  to open: four in all, one per default folder.

The search went straight to step 4: no `RPATH`, no `LD_LIBRARY_PATH`, no `RUNPATH`. Then the cache, which
has no `libjq.so.1`, then the four default folders, and then the error.

```show
title: "The search for libjq.so.1, step by step"
text: "Step through ld.so's search order for acme-query, beside the trace LD_DEBUG=libs printed."
simplifies: "The hardware-capability subfolders ld.so can also search are left out; srv1 has none. The trace's PID column is dropped, and the error line is broken in two."
scene:
  - type: lanes
    from: "pkg-libraries, ld.so search order from ld.so(8); trace from this workbook's output"
    lanes: [{libjq: libjq.so.1}]
    slots: [{rpath: "1 built-in (RPATH)"}, {llp: "2 env (LD_LIBRARY_PATH)"}, {runpath: "3 built-in (RUNPATH)"}, {cache: "4 cache (ld.so.cache)"}, {dflt: 5 default folders}]
  - {type: terminal, host: "root@srv1", prompt: "#", from: "pkg-libraries, glibc ld.so on Debian 13 arm64 (this workbook's output)"}
simulate:
  - caption: "LD_DEBUG=libs makes ld.so print each place it searches. The search for libjq.so.1 starts."
    run:
      cmd: "echo '{\"host\": \"srv1\"}' | LD_DEBUG=libs /opt/acme/bin/acme-query .host"
      out: "find library=libjq.so.1 [0]; searching"
    pins: {now: rpath}
  - caption: "Steps 1 to 3 print nothing: readelf showed no RPATH or RUNPATH, and LD_LIBRARY_PATH isn't set."
    pins: {now: runpath}
    mark: {libjq.rpath: {text: none, tone: muted}, libjq.llp: {text: not set, tone: muted}, libjq.runpath: {text: none, tone: muted}}
  - caption: "Step 4: the cache. It holds 212 libraries, but no libjq.so.1, so no 'trying' line follows."
    run: {out: " search cache=/etc/ld.so.cache", hl: {"search cache=/etc/ld.so.cache": warn}}
    pins: {now: cache}
    mark: {libjq.cache: {text: no entry, tone: warn}}
  - caption: "Step 5: the default folders, two multiarch ones, then /lib and /usr/lib. ld.so tries the name in each."
    run:
      out: |
         search path=/lib/aarch64-linux-gnu:/usr/lib/aarch64-linux-gnu:/lib:/usr/lib		(system search path)
          trying file=/lib/aarch64-linux-gnu/libjq.so.1
          trying file=/usr/lib/aarch64-linux-gnu/libjq.so.1
          trying file=/lib/libjq.so.1
          trying file=/usr/lib/libjq.so.1
      hl: {"trying file=": info}
    pins: {now: dflt}
    mark: {libjq.dflt: {text: 4 files tried, tone: bad}}
  - caption: "Every step came up empty, and /opt/acme/lib was on no list. ld.so stops with the error."
    run:
      out: |
        /opt/acme/bin/acme-query: error while loading shared libraries: libjq.so.1:
         cannot open shared object file: No such file or directory
      hl: {"error while loading shared libraries": bad}
```

### How it works: ldconfig and /etc/ld.so.conf

`ldconfig` builds the cache from the folders listed in `/etc/ld.so.conf`, plus the trusted folders `/lib`
and `/usr/lib` (ldconfig(8)). On Debian, `/etc/ld.so.conf` is a single line that includes every `*.conf`
file in `/etc/ld.so.conf.d/`. So each package or vendor can add its folder in a file of its own, and remove
it again by deleting that file.

Look at the configuration and the start of the cache:

```bash on:srv1
cat /etc/ld.so.conf
head /etc/ld.so.conf.d/*.conf
ldconfig -p | head -3
```

- `head` prints the first ten lines of each file. Given several files, it puts a `==> name <==` line above
  each one.
- `ldconfig -p` prints the cache: a count, then one line per entry. `head -3` keeps the first three lines.

```text
include /etc/ld.so.conf.d/*.conf

==> /etc/ld.so.conf.d/aarch64-linux-gnu.conf <==
# Multiarch support
/usr/local/lib/aarch64-linux-gnu
/lib/aarch64-linux-gnu
/usr/lib/aarch64-linux-gnu

==> /etc/ld.so.conf.d/libc.conf <==
# libc default configuration
/usr/local/lib
212 libs found in cache `/etc/ld.so.cache'
	libz3.so.4 (libc6,AArch64) => /lib/aarch64-linux-gnu/libz3.so.4
	libzstd.so.1 (libc6,AArch64) => /lib/aarch64-linux-gnu/libzstd.so.1
```

Reading the output:

- `include /etc/ld.so.conf.d/*.conf` is the whole of `/etc/ld.so.conf`.
- The two files in `/etc/ld.so.conf.d/` name four folders. Lines starting with `#` are comments.
- `212 libs found in cache` is the number of entries in the cache.
- Each entry reads `soname (kind) => file`. `(libc6,AArch64)` is the kind of library `ldconfig` recorded.
  The file on the right is the soname link, not the real file.

What `ldconfig` does in each folder: it looks only at files named `lib*.so*`. It reads each library's
`SONAME`, makes the soname link to the newest real file, then writes the cache (ldconfig(8)).
`/etc/ld.so.cache` is a binary file; `ldconfig -p` is the way to read it.

The cache is a bargain: the work of looking through folders is done once, when libraries are installed,
instead of at every program start. What you accept in return is that the answer can be out of date. For
ld.so, a folder added without a rebuild simply isn't there yet.

**Predict.** Before you register the folder: would `LD_LIBRARY_PATH=/opt/acme/lib` make `acme-query` start
right now? Look at the file names in `/opt/acme/lib`, and remember what name ld.so searches for.

```bash on:srv1
LD_LIBRARY_PATH=/opt/acme/lib ldd /opt/acme/bin/acme-query
```

```text
	linux-vdso.so.1 (0x0000ee23eed9f000)
	libjq.so.1 => not found
	libc.so.6 => /lib/aarch64-linux-gnu/libc.so.6 (0x0000ee23eeb60000)
	/lib/ld-linux-aarch64.so.1 (0x0000ee23eed50000)
```

It wouldn't. ld.so now searches `/opt/acme/lib`, but for a file named `libjq.so.1`, and the vendor copied only
`libjq.so.1.0.4`. ld.so never reads `SONAME`s to find a library; it opens a file name. Making that name is
`ldconfig`'s job.

```show
title: "ldconfig adds /opt/acme/lib to the cache"
text: "Step through registering the folder, and what the cache and ld.so say after."
simplifies: "Output trimmed to the lines that matter; memory addresses in ldd's lines are left out."
scene: {type: terminal, host: "root@srv1", prompt: "#", from: "pkg-libraries, ldconfig from glibc on Debian 13 arm64 (this workbook's output)"}
simulate:
  - caption: "Before: the cache has 212 entries, none for libjq or libonig."
    run:
      cmd: ldconfig -p | head -3
      out: |
        212 libs found in cache `/etc/ld.so.cache'
        	libz3.so.4 (libc6,AArch64) => /lib/aarch64-linux-gnu/libz3.so.4
        	libzstd.so.1 (libc6,AArch64) => /lib/aarch64-linux-gnu/libzstd.so.1
      hl: {"212 libs": info}
  - caption: "acme.conf adds one line: the folder. Nothing changes until ldconfig runs."
    run: {cmd: echo /opt/acme/lib > /etc/ld.so.conf.d/acme.conf, out: ""}
  - caption: "ldconfig scans the folder, reads each SONAME and makes the two soname links."
    run:
      cmd: "ldconfig -v 2>/dev/null | grep -A3 '^/opt/acme/lib'"
      out: |
        /opt/acme/lib: (from /etc/ld.so.conf.d/acme.conf:1)
        	libonig.so.5 -> libonig.so.5.4.0 (changed)
        	libjq.so.1 -> libjq.so.1.0.4 (changed)
        /usr/local/lib: (from /etc/ld.so.conf.d/libc.conf:2)
      hl: {"(from /etc/ld.so.conf.d/acme.conf:1)": info, "libjq.so.1 -> libjq.so.1.0.4": ok}
  - caption: "The folder now has the two links, named by soname, next to the real files."
    run:
      cmd: ls -l /opt/acme/lib
      out: |
        total 992
        lrwxrwxrwx 1 root root     14 Dec 16 05:26 libjq.so.1 -> libjq.so.1.0.4
        -rw-r--r-- 1 root root 395352 Dec 16 05:24 libjq.so.1.0.4
        lrwxrwxrwx 1 root root     16 Dec 16 05:26 libonig.so.5 -> libonig.so.5.4.0
        -rw-r--r-- 1 root root 617736 Dec 16 05:24 libonig.so.5.4.0
      hl: {"libjq.so.1 -> libjq.so.1.0.4": ok}
  - caption: "The cache maps both sonames into /opt/acme/lib."
    run:
      cmd: "ldconfig -p | grep -E 'libjq|libonig'"
      out: |
        	libonig.so.5 (libc6,AArch64) => /opt/acme/lib/libonig.so.5
        	libjq.so.1 (libc6,AArch64) => /opt/acme/lib/libjq.so.1
      hl: {"/opt/acme/lib/libjq.so.1": ok}
  - caption: "ld.so finds libjq.so.1 at step 4, reads its NEEDED list, and the tool runs."
    run:
      cmd: "echo '{\"host\": \"srv1\"}' | /opt/acme/bin/acme-query .host"
      out: '"srv1"'
      hl: {'"srv1"': ok}
```

**Task 2.** Make `/opt/acme/lib` part of the system's library path, through a file of its own in
`/etc/ld.so.conf.d/`, so that `acme-query` starts for everyone with no `LD_LIBRARY_PATH`. You are done when
`ldconfig -p` maps `libjq.so.1` into `/opt/acme/lib` and the tool prints `"srv1"`.

| Line | What it does |
|---|---|
| `echo /opt/acme/lib > /etc/ld.so.conf.d/acme.conf` | writes a new file with one line, the folder; the name is yours to choose, as long as it ends in `.conf` |
| `ldconfig -v 2>/dev/null \| grep -A3 '^/opt/acme/lib'` | rebuilds the cache; `-v` (verbose) prints each folder and each link it makes. `2>/dev/null` discards its error output, and `grep -A3` keeps the line that starts with `/opt/acme/lib` plus the three after it |
| `ls -l /opt/acme/lib` | the folder again, to see what `ldconfig` added |
| `ldconfig -p \| grep -E 'libjq\|libonig'` | the cache entries for the two libraries |
| `ldd /opt/acme/bin/acme-query` | ld.so's answer now |
| `echo … \| /opt/acme/bin/acme-query .host` | the user's command |

```bash on:srv1
echo /opt/acme/lib > /etc/ld.so.conf.d/acme.conf
ldconfig -v 2>/dev/null | grep -A3 '^/opt/acme/lib'
ls -l /opt/acme/lib
ldconfig -p | grep -E 'libjq|libonig'
ldd /opt/acme/bin/acme-query
echo '{"host": "srv1"}' | /opt/acme/bin/acme-query .host
```

```text
/opt/acme/lib: (from /etc/ld.so.conf.d/acme.conf:1)
	libonig.so.5 -> libonig.so.5.4.0 (changed)
	libjq.so.1 -> libjq.so.1.0.4 (changed)
/usr/local/lib: (from /etc/ld.so.conf.d/libc.conf:2)
total 992
lrwxrwxrwx 1 root root     14 Dec 16 05:26 libjq.so.1 -> libjq.so.1.0.4
-rw-r--r-- 1 root root 395352 Dec 16 05:24 libjq.so.1.0.4
lrwxrwxrwx 1 root root     16 Dec 16 05:26 libonig.so.5 -> libonig.so.5.4.0
-rw-r--r-- 1 root root 617736 Dec 16 05:24 libonig.so.5.4.0
	libonig.so.5 (libc6,AArch64) => /opt/acme/lib/libonig.so.5
	libjq.so.1 (libc6,AArch64) => /opt/acme/lib/libjq.so.1
	linux-vdso.so.1 (0x0000e289dabc0000)
	libjq.so.1 => /opt/acme/lib/libjq.so.1 (0x0000e289daac0000)
	libc.so.6 => /lib/aarch64-linux-gnu/libc.so.6 (0x0000e289da900000)
	/lib/ld-linux-aarch64.so.1 (0x0000e289dab70000)
	libm.so.6 => /lib/aarch64-linux-gnu/libm.so.6 (0x0000e289da850000)
	libonig.so.5 => /opt/acme/lib/libonig.so.5 (0x0000e289da7a0000)
"srv1"
```

(`ldconfig -v` is the same run, telling you what it did; a plain `ldconfig` is enough. Running it twice is
harmless.)

### What happened

Read the output in order:

- **`ldconfig -v`**: `/opt/acme/lib: (from /etc/ld.so.conf.d/acme.conf:1)` names the folder and the file and
  line that brought it in. Below it, the two links it made, each `soname -> real file`, marked `(changed)`: neither
  link existed before this run. The fourth line is simply the next folder `ldconfig` scanned.
- **`ls -l`**: the two real files as before, and now two links (`l` at the start) with the soname as their
  name.
- **`ldconfig -p`**: both sonames, pointing into `/opt/acme/lib`.
- **`ldd`**: every line has a file now, and there are two new lines.
- **The tool** printed `"srv1"`, the value of `host`.

With `libjq.so.1` found, ld.so could read its `NEEDED` list, and the tree grew: `libm.so.6` from the system,
`libonig.so.5` from `/opt/acme/lib`. Both came through the cache, and nothing about the program or the
environment changed. Every program and every user on `srv1` gets the same answer now, which is right for a
library folder the system relies on.

One rule to keep: **after changing `/etc/ld.so.conf.d/` or adding libraries to a folder in it, run
`ldconfig`**. ld.so reads only the cache for those folders, so until the cache is rebuilt the change isn't
there. Removing the folder is the reverse: delete `acme.conf`, run `ldconfig`.

### How packages do this

A Debian library package does all of this for you, in a standard place. The lab's local package files are
on `srv1` (see "What's real here"). Look inside `libjq1`, the package that normally provides `libjq.so.1`,
without installing it:

```bash on:srv1
dpkg-deb -c /opt/pyite/pkg/debian/libjq1_*.deb | grep aarch64-linux-gnu/
d=$(mktemp -d); dpkg-deb -e /opt/pyite/pkg/debian/libjq1_*.deb $d; cat $d/triggers
cat /var/lib/dpkg/info/libc-bin.triggers
```

- `dpkg-deb -c FILE` lists the files a package would install; `grep` keeps the library folder's lines.
- `mktemp -d` makes an empty temporary folder and prints its name, kept in `$d`. `dpkg-deb -e FILE $d`
  extracts the package's control files (its scripts and settings, not the program files) into it, and
  `cat $d/triggers` shows the one about triggers.
- `/var/lib/dpkg/info/libc-bin.triggers` is the same kind of file for the installed `libc-bin` package.

In the output, the first three lines are the package's files: the folder, the real file (same size as
Acme's copy, 395,352 bytes) and the soname link. The next two lines are `libjq1`'s triggers file. The rest is
`libc-bin`'s, with the comments its authors wrote.

```text
drwxr-xr-x root/root         0 2026-09-23 07:19 ./usr/lib/aarch64-linux-gnu/
-rw-r--r-- root/root    395352 2026-09-23 07:19 ./usr/lib/aarch64-linux-gnu/libjq.so.1.0.4
lrwxrwxrwx root/root         0 2026-09-23 07:19 ./usr/lib/aarch64-linux-gnu/libjq.so.1 -> libjq.so.1.0.4
# Triggers added by dh_makeshlibs/13.24.2
activate-noawait ldconfig
# For standard directories the ldconfig call can be delayed, the dynamic
# linker will search the standard directories itself, which will incur a
# small performance penalty.
#
# For non-standard directories listed in /etc/ld.so.conf or in a file in
# /etc/ld.so.conf.d/, the call to ldconfig is essential and can not be
# skipped, otherwise libraries won't be found. Therefore declare ldconfig
# as interest-await.
interest-await ldconfig
```

Three differences from the vendor's copy:

1. **The name comes from the soname.** `libjq.so.1` gives the package name `libjq1` (Debian Policy §8.1).
2. **The folder is already on the list.** The package puts the library in the multiarch folder, which ld.so
   searches anyway.
3. **The soname link comes in the package.** So the library is usable the moment dpkg unpacks it, before
   `ldconfig` runs (Debian Policy §8.1).

That leaves the cache. dpkg brings it up to date with a **trigger**: a named event that one package can
raise and another package can ask to be told about (deb-triggers(5)). It works in three steps:

- The library package *activates* the trigger named `ldconfig`, as Policy §8.1.1 requires. That is the
  `activate-noawait ldconfig` line in `libjq1`'s file.
- `libc-bin`, the package that owns `ldconfig`, declares *interest* in that trigger: its
  `interest-await ldconfig` line.
- When the trigger fires, `libc-bin`'s maintainer script runs `ldconfig`
  (`/var/lib/dpkg/info/libc-bin.postinst`).

**Why the detour?** If each library package rebuilt the cache itself, installing fifty of them would
rebuild it fifty times. Triggers let
events caused by one package, but of interest to another, be "recorded and aggregated, and processed
later", which "reduces duplication of processing"
([Ubuntu blueprint: dpkg triggers](https://blueprints.launchpad.net/ubuntu/+spec/dpkg-triggers)).

The cost is a short delay, and that is where
the third difference above earns its place: with the soname link already in the package, the library can
be found before the rebuild has run.

Many library packages installed at once cost one `ldconfig` run.

<details class="deeper"><summary>Going deeper: where triggers came from</summary>

Ian Jackson registered the plan for triggers with Ubuntu in May 2007. Rebuilding the library cache was one of the first two uses ([Ubuntu blueprint: dpkg triggers](https://blueprints.launchpad.net/ubuntu/+spec/dpkg-triggers)).

</details>

```quiz
question: "You copy a newer libfoo.so.2.1 into /opt/acme/lib, which is already in acme.conf. Programs still load the old libfoo.so.2.0. Why?"
choices:
  - text: "The cache and the soname link still point at the old file; run ldconfig"
    correct: true
    why: "ldconfig makes the soname link to the newest real file and rewrites the cache; until it runs, nothing changed for ld.so."
  - text: "ld.so always loads the oldest version it finds"
    why: "ld.so loads the file the soname link and the cache name; picking the newest is ldconfig's job, at the time it runs."
  - text: "Programs must be rebuilt against the new version"
    why: "Not while the soname stays libfoo.so.2; that is the point of the soname."
```

```quiz
question: "A program has no RPATH or RUNPATH and LD_LIBRARY_PATH isn't set. Where can ld.so find its libraries?"
choices:
  - text: "Only through /etc/ld.so.cache and the default folders"
    correct: true
    why: "Steps 1 to 3 are empty, so the cache (built from /etc/ld.so.conf) and the built-in folders are all that is left."
  - text: "Anywhere on the disk; ld.so scans until it finds a match"
    why: "ld.so searches a fixed, short list; LD_DEBUG=libs shows every file it tried."
  - text: "Next to the program, in the same folder"
    why: "Only if the program's RUNPATH or RPATH says so, for example with $ORIGIN; there's no such default."
```

## Part 3 — One program, its own libraries: LD_LIBRARY_PATH

### The idea

The beta of the next version comes with its own copy of the libraries, in `/opt/acme-beta/lib`. You want
the beta to use those. Everything else, the release included, should go on using the cache.

Adding the beta's folder to `/etc/ld.so.conf.d/` would be wrong. Both folders hold a `libjq.so.1`, so the
cache would list both, and ld.so takes the first entry that fits, for every program. Which one comes first
depends on the order `ldconfig` read the folders in, not on what you meant.

This is what `LD_LIBRARY_PATH` is for. It is a list of folders searched at step 2, before the cache, but
only by programs that have the variable in their environment.

Look first at what the beta gets today:

```bash on:srv1
ldd /opt/acme-beta/bin/acme-query | grep -E 'jq|onig'
```

```text
	libjq.so.1 => /opt/acme/lib/libjq.so.1 (0x0000fa60ce4c0000)
	libonig.so.5 => /opt/acme/lib/libonig.so.5 (0x0000fa60ce1a0000)
```

The beta runs, but with the release's libraries: the cache answers for every program. A test of the beta like
this would test the wrong code.

### How it works

An environment variable is passed down: a process copies it to every program it starts, they copy it to
theirs, and so on (`shell-environment-variables`). Where you set it decides how far it reaches:

- In a user's login files, it reaches everything that user runs.
- In front of one command, `VAR=value command`, it reaches that command only.

A small **wrapper** script uses the second form. It sets the variable for one program and then replaces
itself with that program (`exec`). Users run the wrapper and never set anything themselves.

`LD_LIBRARY_PATH` applies to every library the program loads, the whole tree, not only to its direct needs. A
library that isn't in the folder is still found the normal way, through the cache.

```show
title: "LD_LIBRARY_PATH reaches the beta, and only the beta"
text: "Step through running the wrapper, then the release, from the same shell."
simplifies: "The wrapper's own shell, which ld.so also loads, and the libc and libm lookups are left out."
stage:
  nodes:
    bash: {at: [40, 160], icon: "⌨", label: "your bash"}
    wrapper: {at: [260, 40], icon: "📄", label: "acme-beta (sh)"}
    beta: {at: [500, 40], icon: "⚙", label: "beta acme-query"}
    betalib: {at: [740, 40], icon: "📁", label: "/opt/acme-beta/lib"}
    release: {at: [260, 280], icon: "⚙", label: "release acme-query"}
    cache: {at: [500, 280], icon: "🗂", label: "/etc/ld.so.cache"}
  links:
    - bash-wrapper
    - wrapper-beta
    - beta-betalib
    - bash-release
    - release-cache
tables:
  "libjq.so.1 comes from":
    columns: [program, LD_LIBRARY_PATH, libjq.so.1]
    rows: []
simulate:
  - caption: "You run acme-beta. Your shell has no LD_LIBRARY_PATH, and the wrapper starts with none."
    send: [{from: bash, to: wrapper, label: "acme-beta -n 1", color: "#1c7ed6"}]
  - caption: "The wrapper sets LD_LIBRARY_PATH for one command and execs the beta in its place. The beta's environment has it."
    send: [{from: wrapper, to: beta, label: "LD_LIBRARY_PATH=…beta/lib", color: "#1c7ed6"}]
    ports: {beta:wrapper: {text: "LLP set", tone: info}}
  - caption: "The beta's ld.so searches LD_LIBRARY_PATH at step 2, before the cache, and finds libjq.so.1 and libonig.so.5 there."
    send: [{from: beta, to: betalib, label: "libjq, libonig", color: "#2b8a3e"}]
    tables: {"libjq.so.1 comes from": {set: [[beta, /opt/acme-beta/lib, /opt/acme-beta/lib]]}}
  - caption: "You run the release from the same shell. Its environment never had the variable, so its ld.so goes to the cache, as in Part 2. The end result: one shell, the same soname, two different files. The variable reached only the program the wrapper started."
    send: [{from: bash, to: release, label: "acme-query", color: "#1c7ed6"}, {from: release, to: cache, label: "libjq.so.1?", color: "#2b8a3e", at: 0.8}]
    tables: {"libjq.so.1 comes from": {set: [[release, "not set", /opt/acme/lib]]}}
```

**Predict.** With the wrapper in place, which folder will `ldd /opt/acme/bin/acme-query`, typed in your shell,
show for `libjq.so.1`?

**Task 3.** Create `/usr/local/bin/acme-beta`, a wrapper that runs `/opt/acme-beta/bin/acme-query` with the
beta's own libraries and passes on all its arguments. Nothing about the beta goes into `/etc/ld.so.conf` or
`/etc/ld.so.conf.d/`, and the release must still use `/opt/acme/lib`. Check with `LD_DEBUG=libs` where the
beta's `libjq.so.1` came from; `-n 1` makes the tool print `1` without reading any input.

| Line | What it does |
|---|---|
| `cat > /usr/local/bin/acme-beta <<'SH'` … `SH` | writes the lines in between into the file. `<<'SH'` (a *here document*) feeds the lines up to the one that says `SH`; the quotes stop the shell from expanding `$@` while writing (bash(1), "Here Documents") |
| `#!/bin/sh` | the first line of the script names the program that runs it, `/bin/sh` |
| `LD_LIBRARY_PATH=/opt/acme-beta/lib exec … "$@"` | sets the variable for this one command, and `exec` replaces the script with the beta. `"$@"` passes on all the wrapper's arguments unchanged |
| `chmod 755 /usr/local/bin/acme-beta` | lets everyone run it; only its owner, root, can change it |
| `LD_DEBUG=libs /usr/local/bin/acme-beta -n 1 2>&1 \| grep -E '…'` | runs the wrapper with the trace on. `2>&1` joins the trace (error output) to normal output so `grep` can filter it; `grep` keeps the search lines, the `calling init` lines and the tool's own `1` |
| `ldd /opt/acme/bin/acme-query \| grep jq` | where the release gets `libjq.so.1` now |
| `echo "LD_LIBRARY_PATH=[$LD_LIBRARY_PATH]"` | your own shell's value; the brackets make an empty value visible as `[]` |

```bash on:srv1
cat > /usr/local/bin/acme-beta <<'SH'
#!/bin/sh
# the acme-query beta, with the beta's own libraries; only this program sees them
LD_LIBRARY_PATH=/opt/acme-beta/lib exec /opt/acme-beta/bin/acme-query "$@"
SH
chmod 755 /usr/local/bin/acme-beta
LD_DEBUG=libs /usr/local/bin/acme-beta -n 1 2>&1 | grep -E 'find library|search path|trying|calling init|^1'
ldd /opt/acme/bin/acme-query | grep jq
echo "LD_LIBRARY_PATH=[$LD_LIBRARY_PATH]"
```

```text
       546:	find library=libc.so.6 [0]; searching
       546:	  trying file=/lib/aarch64-linux-gnu/libc.so.6
       546:	calling init: /lib/ld-linux-aarch64.so.1
       546:	calling init: /lib/aarch64-linux-gnu/libc.so.6
       546:	find library=libjq.so.1 [0]; searching
       546:	 search path=/opt/acme-beta/lib		(LD_LIBRARY_PATH)
       546:	  trying file=/opt/acme-beta/lib/libjq.so.1
       546:	find library=libc.so.6 [0]; searching
       546:	 search path=/opt/acme-beta/lib		(LD_LIBRARY_PATH)
       546:	  trying file=/opt/acme-beta/lib/libc.so.6
       546:	  trying file=/lib/aarch64-linux-gnu/libc.so.6
       546:	find library=libm.so.6 [0]; searching
       546:	 search path=/opt/acme-beta/lib		(LD_LIBRARY_PATH)
       546:	  trying file=/opt/acme-beta/lib/libm.so.6
       546:	  trying file=/lib/aarch64-linux-gnu/libm.so.6
       546:	find library=libonig.so.5 [0]; searching
       546:	 search path=/opt/acme-beta/lib		(LD_LIBRARY_PATH)
       546:	  trying file=/opt/acme-beta/lib/libonig.so.5
       546:	calling init: /lib/ld-linux-aarch64.so.1
       546:	calling init: /lib/aarch64-linux-gnu/libc.so.6
       546:	calling init: /opt/acme-beta/lib/libonig.so.5
       546:	calling init: /lib/aarch64-linux-gnu/libm.so.6
       546:	calling init: /opt/acme-beta/lib/libjq.so.1
1
```

```text
	libjq.so.1 => /opt/acme/lib/libjq.so.1 (0x0000f5e3c8480000)
LD_LIBRARY_PATH=[]
```

### What happened

Read the trace in two halves. One process ID, `546`, covers both, because `exec` keeps the process and
only swaps the program in it.

1. **The wrapper's shell.** The first four lines are ld.so starting `/bin/sh`, which needs only `libc.so.6`.
   The shell's environment has no `LD_LIBRARY_PATH` yet, so `libc.so.6` is found in the system folder.
2. **The beta.** `exec` replaced the shell with the beta, and a fresh ld.so run began. Every search now
   starts with `search path=/opt/acme-beta/lib (LD_LIBRARY_PATH)`:
   - `libjq.so.1` and `libonig.so.5` were there, at the first try.
   - `libc.so.6` and `libm.so.6` weren't, so ld.so went on down its list and found them in the system
     folder.

The `calling init` lines are ld.so running each library's start-up code. They name the file actually
loaded, and that is what the check looks for: `/opt/acme-beta/lib/libjq.so.1`. The last line, `1`, is the
beta's own output.

Your own shell's `LD_LIBRARY_PATH` is still empty, and the release still gets `/opt/acme/lib` from the cache.
The variable lived only in the beta's process.

**Why not set it system-wide?** It is tempting to put `export LD_LIBRARY_PATH=/opt/acme/lib` in
`/etc/profile` instead of doing Task 2. Then every program every user starts would search that folder before
the cache. Any library in it with the same soname as a system library would quietly replace the system's copy
for all programs, including ones that have nothing to do with Acme.

Programs that no login shell starts,
such as services started by systemd, would not get the variable at all (`/etc/profile` is read by login shells,
bash(1) "INVOCATION"), so the same tool would work for a user and fail as a
service. And setuid programs ignore it (see Security lens). `ldconfig` gives one answer, for everything, kept
in one file you can read with `ldconfig -p`.

```quiz
question: "You put export LD_LIBRARY_PATH=/opt/acme-beta/lib in your ~/.bashrc. What changes?"
choices:
  - text: "Every program you start from your shells searches the beta folder first, so your release acme-query loads the beta libraries too"
    correct: true
    why: "The variable is inherited by every child; step 2 of the search comes before the cache for all of them."
  - text: "Only acme-query is affected, because only it needs libjq"
    why: "Every program searches LD_LIBRARY_PATH; acme-query is merely the one with matching sonames in that folder today."
  - text: "Every user on srv1 gets the beta libraries"
    why: "~/.bashrc is read by your shells only; other users' processes don't inherit your environment."
```

```quiz
question: "LD_DEBUG=libs shows the beta trying /opt/acme-beta/lib/libc.so.6 and then /lib/aarch64-linux-gnu/libc.so.6. Is something wrong?"
choices:
  - text: "No: LD_LIBRARY_PATH is tried first for every library, and a library that isn't there is found the normal way"
    correct: true
    why: "The folder is added to the front of the search, not used instead of it; libc comes from the system as before."
  - text: "Yes: the beta folder is missing libc.so.6, so the beta is broken"
    why: "The beta never needed its own libc; ld.so found the system's at the next step and the beta printed 1."
  - text: "Yes: LD_LIBRARY_PATH should have stopped ld.so using the system folders"
    why: "LD_LIBRARY_PATH only adds folders, searched before the cache; it never removes the others."
```

## Summary

- A program built against a shared library holds only the library's name. The dynamic linker finds and loads the file each time the program starts.
- The name the linker looks for is the soname. It changes only when the library changes in a way that breaks programs built against the old one.
- When a library is missing, the linker stops before the program's own code runs. A missing library can hide others that only it needs.
- The linker searches a short, fixed list of places in a fixed order: paths inside the program, the environment variable, the cache, then the default folders.
- You registered the vendor's folder in a configuration file of its own and rebuilt the cache, and the tool then started for every user.
- A change to the folders or the configuration reaches programs only after ldconfig has run again.
- The library path variable reaches only the programs that inherit it. You used a wrapper so that only the beta saw its own libraries.
- Debian's library packages do this work themselves: they ship the soname link and raise a trigger that rebuilds the cache.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Shared library | Code in one file that many programs use, joined to a program when it starts | Shared libraries |
| Dynamic linker | The helper program, ld.so, that finds and loads a program's libraries | The dynamic linker, ld.so |
| Dynamic section | The list in a program or library that names the libraries it needs | The dynamic linker, ld.so |
| Real name | The library file's own name, with the full version | Three names for one library |
| Soname | The name written inside a library, which programs ask for at run time | Three names for one library |
| Linker name | The name without a version, used only when a developer builds a program | Three names for one library |
| Linker cache | A file listing sonames and where each one is found | Part 2 |
| Multiarch folder | A folder for the libraries of one processor architecture | Part 2 |
| Trigger | A named event that one package raises and another asks to be told about | How packages do this |
| Wrapper | A small script that sets the environment for one program and then runs it | Part 3 |
| Secure-execution mode | The mode in which the linker ignores the library path variable, used for programs that change user or group | Part 2, Security lens |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check pkg-libraries
```

## Security lens

- **Secure-execution mode.** If a program changes its user or group when it starts (a set-user-ID or
  set-group-ID program such as `passwd` or `chfn`), or gains capabilities, ld.so runs it in secure-execution
  mode: `LD_LIBRARY_PATH` is ignored and removed from the environment, and so is `LD_DEBUG`. `LD_PRELOAD`, a
  list of libraries to load before all others, is limited to the standard folders and to libraries that are
  themselves set-user-ID (ld.so(8), "Secure-execution mode"). Otherwise any user could make a root-owned
  program load their own code. You can watch it as an unprivileged user:

  ```bash on:srv1
  ls -l /usr/bin/chfn
  su -s /bin/sh nobody -c 'LD_DEBUG=libs /usr/bin/chfn --help 2>&1 | head -3; echo ---; LD_DEBUG=libs /usr/bin/id 2>&1 | head -3'
  ```

  ```text
  -rwsr-xr-x 1 root root 70760 Apr 19  2025 /usr/bin/chfn
  Usage: chfn [options] [LOGIN]

  Options:
  ---
         633:	find library=libselinux.so.1 [0]; searching
         633:	 search cache=/etc/ld.so.cache
         633:	  trying file=/lib/aarch64-linux-gnu/libselinux.so.1
  ```

  `su -s /bin/sh nobody -c '…'` runs the quoted commands once as the unprivileged user `nobody`, then returns to root;
  `-s /bin/sh` picks the shell that runs them. Run as root, `su` asks for no password (the `pam_rootok`
  line in `/etc/pam.d/su`). Inside, each program runs with `LD_DEBUG=libs`, and `head -3` keeps the first three
  lines; `echo ---` draws a line between the two.

  The `s` in `-rwsr-xr-x` is the set-user-ID bit. `chfn` printed only its own help, no trace; `id`, an
  ordinary program, printed ld.so's trace.
- **Who can write a library folder controls every program that loads from it.** A folder in
  `/etc/ld.so.conf.d/` is searched by every program on the system, root's included, so it must be writable by
  root only. `ls -ld /opt/acme/lib` should show `drwxr-xr-x root root`. The same goes for the files in
  `/etc/ld.so.conf.d/` and for any folder in an `LD_LIBRARY_PATH`. An empty entry in `LD_LIBRARY_PATH` (a
  leading or trailing colon, or `::`) means the current folder (ld.so(8)), so a script with
  `LD_LIBRARY_PATH=$EXTRA:/opt/x` and an empty `$EXTRA` loads libraries from wherever it happens to run.
- **ldd on untrusted files.** See Part 1: read an unknown binary's needs with `objdump -p` or `readelf -d`.
- **Libraries outside the package manager don't get security updates.** The vendor's `libjq` under `/opt` is
  invisible to apt: when Debian ships a fixed `libjq1`, Acme's copy stays as it is. Ask vendors which library
  versions they bundle, and who updates them.

Debian applies the same reasoning to its own packages, which shouldn't carry private copies of shared
code. Its policy lists the troubles of duplicated code and ends with the one it calls most important: it
"increases the difficulty of handling security vulnerabilities"
([Debian Policy §4.13, note 17](https://www.debian.org/doc/debian-policy/ch-source.html#embedded-code-copies)).
One fix in one shared file is easy to verify. The same fix in twenty copies means finding the twenty
copies first.

## Further consideration

1. ld.so(8) describes `$ORIGIN`, which a `RUNPATH` can use to mean "the folder this program is in", so a
   program in `somedir/bin` finds `somedir/lib` wherever it is unpacked. If Acme built its tool that way, Tasks
   2 and 3 would be unnecessary. What would you lose, as the administrator, compared with `ldconfig`?
2. Two vendors each ship a `libonig.so.5` of a different version, and both folders are in
   `/etc/ld.so.conf.d/`. `ldconfig -p` lists two entries for one soname, and every program gets the first.
   How would you find out which one that is, and how would you give each vendor's tool its own copy?

## Reference

- [ld.so(8)](https://manpages.debian.org/trixie/manpages/ld.so.8.en.html): the interpreter, the search order (`DT_RPATH`, `LD_LIBRARY_PATH`, `DT_RUNPATH`, the cache, the default path), `LD_LIBRARY_PATH`, `LD_PRELOAD`, `LD_DEBUG`, `$ORIGIN`, secure-execution mode (Concepts, Parts 1–3, Security lens, Further consideration)
- [ldd(1)](https://manpages.debian.org/trixie/manpages/ldd.1.en.html): how ldd works through `LD_TRACE_LOADED_OBJECTS`, and the warning about untrusted executables (Part 1, Security lens)
- [ldconfig(8)](https://manpages.debian.org/trixie/manpages/ldconfig.8.en.html): `/etc/ld.so.conf`, trusted folders, `lib*.so*` files, the link pattern, `-p`, `-v` (Concepts, Part 2)
- [vdso(7)](https://manpages.debian.org/trixie/manpages/vdso.7.en.html): `linux-vdso.so.1` (Part 1)
- [readelf(1)](https://manpages.debian.org/trixie/binutils-common/readelf.1.en.html) and [objdump(1)](https://manpages.debian.org/trixie/binutils-common/objdump.1.en.html): `readelf -d`, `objdump -p` (Part 1)
- [bash(1)](https://manpages.debian.org/trixie/bash/bash.1.en.html): "INVOCATION", `/etc/profile` read by login shells; "Special Parameters", `$?`; "Here Documents" (Parts 1 and 3)
- [jq manual](https://jqlang.org/manual/): filters such as `.host`, the option `-n` (Parts 1–3)
- [GNU coreutils, "What information is listed"](https://www.gnu.org/software/coreutils/manual/html_node/What-information-is-listed.html): the `total` line of `ls -l`, in 1,024-byte blocks (Part 1)
- [dpkg-deb(1)](https://manpages.debian.org/trixie/dpkg/dpkg-deb.1.en.html): `-c` (contents) and `-e` (control files) (Part 2)
- [su(1)](https://manpages.debian.org/trixie/util-linux/su.1.en.html): `-s` and `-c`; root switches without a password through `pam_rootok` in `/etc/pam.d/su` (Security lens)
- [deb-triggers(5)](https://manpages.debian.org/trixie/dpkg-dev/deb-triggers.5.en.html): `activate-noawait` and `interest-await` in a package's `triggers` file (Part 2)
- [Debian Policy §8.1 Run-time shared libraries](https://www.debian.org/doc/debian-policy/ch-sharedlibs.html#run-time-shared-libraries): package names from the soname, the package ships the soname link, sonames change only on incompatible changes (Concepts, Part 2)
- [Debian Policy §8.1.1 ldconfig](https://www.debian.org/doc/debian-policy/ch-sharedlibs.html#ldconfig): library packages activate the `ldconfig` trigger (Part 2)
- [Debian Policy §8.4 Development files](https://www.debian.org/doc/debian-policy/ch-sharedlibs.html#development-files): the unversioned linker-name link is in the `-dev` package (Concepts)
- Measured on `srv1`: `/etc/ld.so.conf.d/*.conf`, the `libjq1` package's files and `triggers`, `/var/lib/dpkg/info/libc-bin.triggers` and `libc-bin.postinst` (Part 2)
- Ulrich Drepper, ["How To Write Shared Libraries"](https://www.akkadia.org/drepper/dsohowto.pdf), version 4.1.2, 10 December 2011: libraries at fixed addresses before ELF, why the kernel hands over to the dynamic linker, versioning by file name and by symbol, why DT_RPATH is deprecated (Introduction, Concepts, Part 2)
- [Executable and Linkable Format](https://en.wikipedia.org/wiki/Executable_and_Linkable_Format), Wikipedia: ELF first published for System V Release 4 (Introduction)
- Ian Jackson, [dpkg triggers feature](https://blueprints.launchpad.net/ubuntu/+spec/dpkg-triggers), Ubuntu blueprint, registered 1 May 2007: what triggers are for, and the ldconfig use (Part 2)
- [Debian Policy §4.13 Embedded code copies](https://www.debian.org/doc/debian-policy/ch-source.html#embedded-code-copies): why private copies of libraries are a security problem (Security lens)
