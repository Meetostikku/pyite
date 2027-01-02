# Filters: cut, sort, tr, sed and awk

## Introduction

**What it is, and the problem.** Finding the right lines is often only half the job. A question such as "which client sent the most requests" or "how much data did we serve" needs the lines cut into fields, sorted, counted, rewritten or added up. A **filter** is a small program that reads text, changes it in one way and passes it on, and a pipeline of filters answers questions none of them could alone. This lab builds such pipelines on `srv1` with `cut`, `tr`, `sort`, `uniq`, `sed` and `awk`.

**Where it came from.** The module's primer, `shell-primer`, tells how pipes made filters possible. Small tools that each do one job were a deliberate choice at Bell Labs, where Unix was written. Doug McIlroy, a department head at Bell Labs, recalls that the "stream-transformation model" was already visible in early programs such as wc, cat and uniq. Once pipes arrived, it "was deliberately followed in the design of later programs" such as tr (McIlroy, Fourth Edition) and sed (Lee McMahon, Seventh Edition). Ken Thompson changed sort to work as a filter during what McIlroy calls "the pipeline revolution" ([McIlroy, 1987](https://mcilroy.cs.dartmouth.edu/reader.pdf)).

**Where this lab fits.** This is lab 3 of four in the series `shell-text`. It reshapes the lines that `shell-text-regex` taught you to find, with the same regular expressions. The last lab of the series, `shell-text-editing`, makes the same kind of change by hand, in vim and nano.

## Before you start

- `shell-first-steps-files-and-pipes`: `head`, `tail -f`, `sort`, `uniq -c`, `wc -l`.
- shell-text-streams: standard input and output, pipes, and > into a file.
- `shell-text-regex`: anchors, bracket expressions, extended regular expressions (ERE) and groups.

This is lab 3 of a series of four.

## Scenario

Last lab you found the lines that matter with `grep`. Now the office manager has questions that finding alone can't answer:

- a clean list of staff e-mail addresses for the new mail system;
- which client sent the shop the most requests;
- a copy of the access log that is safe to send to a supplier;
- how much data the shop actually served.

In this lab you answer each one on `srv1` with a **pipeline**: a chain of small programs, each passing its output to the next.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

Open a terminal on `srv1`; you are `root`.

> **What's real here.** Every program in this lab is the real one Debian ships, so each pipeline works unchanged on a real server. The data is staged: when the lab started, it wrote a six-person staff list into `/srv/data/staff.csv` and the same 25-line web log you searched in `shell-text-regex` into `/srv/logs/access.log`. There is no mail system or supplier: they are the story that gives each question a reason. A real log has thousands or millions of lines; the pipelines are the same, and they are how you answer questions about logs too long to read.

## Concepts for this lab

### A filter, and why there are so many

A **filter** is a program that reads text on its standard input (stdin), changes it, and writes the result on its standard output (stdout). Each filter does one job:

- `cut` keeps some columns;
- `tr` swaps characters;
- `sort` orders lines;
- `uniq` folds repeated lines into one;
- `sed` edits lines;
- `awk` computes with fields.

Lab `shell-text-streams` showed how a pipe, `|`, joins one program's stdout to the next one's stdin. So filters chain into a pipeline, which you read left to right like a sentence. When a filter is given a file name, it reads the file instead of stdin.

The habit that makes pipelines easy: build them one stage at a time, and look at the output after each stage before adding the next.

### What filters agree on, and what they don't

Small tools that each do one job were a deliberate choice at Bell Labs, where Unix was written. A 1978 foreword by Doug McIlroy, a department head there, and two colleagues gave the rules a filter follows. "Expect the output of every program to become the input to another, as yet unknown, program", and "Don't clutter output with extraneous information" ([Wikipedia, Unix philosophy](https://en.wikipedia.org/wiki/Unix_philosophy)). As this lesson's own reading of that rule, it is why cut prints no title above its column and uniq prints no total line: the next program would have to remove them.

The cost is that the tools were written by different people at different times, and they don't agree on details. McIlroy quotes a bug note in the Unix manual saying the conventions of join, sort, comm, uniq, look and awk "are wildly incongruous", and compares them to American weights and measures ([McIlroy, 1987](https://mcilroy.cs.dartmouth.edu/reader.pdf)). You will see it in this lab: the field delimiter is set with -d for cut, with -t for sort and with -F for awk.

### Lines, fields and delimiters

All these tools see text as **lines**. Most of them split each line into **fields** (columns) at a **delimiter**, a character that separates one field from the next. The two files in this lab use the two common delimiters:

| File | Delimiter | Example line | Field 1 |
|---|---|---|---|
| `/srv/data/staff.csv` | comma | `Alice Moreau,Sales,Alice.Moreau@Example.NET,Paris` | `Alice Moreau` |
| `/srv/logs/access.log` | space | `198.51.100.23 - - [14/Dec/2026:09:00:02 +0000] "GET / HTTP/1.1" 200 5120 "-" "Mozilla/5.0"` | `198.51.100.23` |

`staff.csv` is a comma-separated values (CSV) file, the format spreadsheets export. Its first line is a **header** that names the columns: `name,department,email,office`. It is not data.

In the access log, count the space-separated pieces from the left. Field 9 is the status code (`200` above) and field 10 the bytes sent (`5120`). Fields 4 and 5 are the two halves of the time, and fields 6 to 8 the three parts of the request, because each space starts a new field. Lab `shell-text-regex` explains this log format.

### The tools at a glance

| Tool | Question it answers | Example |
|---|---|---|
| `cut -d, -f3` | "just column 3" | e-mail addresses |
| `tr 'A-Z' 'a-z'` | "these characters, as those" | lower case |
| `sort`, `sort -n`, `sort -rn`, `sort -u` | "in order"; numerically; largest first; without repeats | rankings |
| `uniq -c` | "how many in a row" | counts after `sort` |
| `head -n N`, `tail -n N`, `tail -n +N` | first N lines; last N; from line N on | the top 1; skip a header |
| `wc -l`, `wc` | lines; lines, words and bytes | sizes |
| `sed` | "change or pick lines by pattern or number" | rewrite a field |
| `awk` | "compute with fields" | sums, conditions |

## Part 1 — Columns and characters: cut, tr and sort

### The idea

The new mail system wants one address per line, lower case, sorted. The staff list has the addresses in its third column, typed by many people over the years in assorted capitals.

Three filters do it: `cut` takes the column, `tr` changes the case, `sort` orders the result. The header line has to go first, or the word `email` ends up in the list.

### How they work

**cut.** `cut -d, -f3` splits each line at every comma and prints field 3:

- `-d,` sets the delimiter to a comma (`-d` for delimiter, then the character);
- `-f3` picks field 3 (`-f` for field).

`cut` has no idea of quoting, so a field that itself contains a comma breaks it.

A second quiet behavior is worth knowing before you trust its output. The Portable Operating System Interface (POSIX) standard says that with -f, "lines with no field delimiters shall be passed through intact, unless -s is specified". So a stray line with no comma, such as a note someone typed at the end of the file, comes out whole among the addresses instead of being dropped ([POSIX, cut](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/cut.html)). Adding -s drops such lines.

**tr.** `tr SET1 SET2` copies stdin to stdout, replacing each character of SET1 with the character at the same position in SET2 (GNU Coreutils manual). In `tr 'A-Z' 'a-z'`, `A-Z` means every capital letter and `a-z` every small one, so each capital becomes its small letter. `tr` only reads stdin: it takes no file name, so it always sits after a pipe.

**tail.** `tail -n +2` prints from line 2 on, which drops a header of one line. (Without the `+`, `tail -n 2` would print the *last* two lines.)

<details class="deeper"><summary>Going deeper: more of cut and tr</summary>

`cut -c1-12` cuts by character positions instead of fields, here characters 1 to 12. For files whose fields may contain the delimiter inside quotes, use `awk` with care, or a real CSV tool.

`tr -d ' '` deletes the characters listed (here spaces), and `tr -s ','` squeezes runs of a character into one. In a `tr` set, `'[:upper:]' '[:lower:]'` does the same job as `'A-Z' 'a-z'`, with the named classes from lab `shell-text-regex`.

The range syntax of tr is not the same everywhere, which shows how old tools carry history. The POSIX rationale says implementations "differ widely": on historical System V systems a range needed square brackets, as in tr '[a-z]' '[A-Z]', while BSD (Berkeley Software Distribution) systems wrote tr a-z A-Z. POSIX chose the bare form "to avoid breaking large numbers of BSD scripts" ([POSIX, tr](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/tr.html)).

The same rationale notes that ranges follow the current collation order, the order in which the **locale** (the system's language settings) sorts characters, "to support, for example, accented characters", and the standard defines classes such as upper by the locale's character-type settings. So what counts as a capital letter for the named classes is decided by the locale, not by a fixed list of 26 letters. For this lab's plain English addresses, both forms give the same result.

</details>

Try the pieces one at a time:

- `head -n 3` prints the first three lines of the file;
- `cut -d, -f3 … | head -n 3` takes field 3 of every line, and shows the first three results;
- `echo 'Hello World' | tr 'A-Z' 'a-z'` feeds two words to `tr` to show what it does.

```bash on:srv1
head -n 3 /srv/data/staff.csv
cut -d, -f3 /srv/data/staff.csv | head -n 3
echo 'Hello World' | tr 'A-Z' 'a-z'
```

```text
name,department,email,office
Alice Moreau,Sales,Alice.Moreau@Example.NET,Paris
Bob Okafor,IT,bob.okafor@example.net,Lagos
email
Alice.Moreau@Example.NET
bob.okafor@example.net
hello world
```

The first three lines are the file's start: the header and two staff. The next three are field 3 of those same lines; note that the header's field 3, `email`, came along. The last line is `Hello World` in lower case.

```show
title: "One staff line through four filters"
text: "Step through tail -n +2 | cut -d, -f3 | tr 'A-Z' 'a-z' | sort with the header and Alice's line."
simplifies: "Two of the seven lines are followed, and Alice's full line is cut short; all four programs really run at once."
scene:
  type: lanes
  from: "shell-text-filters, coreutils on pyite/linux (head, cut and tr output, README)"
  lanes: [{header: header line}, {alice: "Alice's line"}]
  slots: [{csv: staff.csv}, {tail: tail -n +2}, {cut: "cut -d, -f3"}, {tr: "tr 'A-Z' 'a-z'"}, {sort: sort}]
simulate:
  - caption: "head -n 3 shows the file's start: the header name,department,email,office, then Alice Moreau,Sales,Alice.Moreau@Example.NET,Paris."
    pins: {now: csv}
    mark: {header.csv: {text: "name,department,…", tone: muted}, alice.csv: {text: "Alice Moreau,Sales,…", tone: info}}
  - caption: "tail -n +2 starts at line 2, so the header never leaves it. Alice's line passes on whole."
    pins: {now: tail}
    mark: {header.tail: {text: "dropped", tone: bad}, alice.tail: {text: "Alice Moreau,Sales,…", tone: info}}
  - caption: "cut splits the line at each comma and keeps field 3, the address, in its mixed capitals."
    pins: {now: cut}
    mark: {alice.cut: {text: "Alice.Moreau@Example.NET", tone: info}}
  - caption: "tr maps each capital to its small letter and leaves every other character alone."
    pins: {now: tr}
    mark: {alice.tr: {text: "alice.moreau@example.net", tone: info}}
  - caption: "sort waits for the last of the six addresses, then writes them in order. alice.moreau@example.net comes first."
    pins: {now: sort}
    mark: {alice.sort: {text: "line 1 of 6", tone: ok}}
```

**Predict.** Without `tail -n +2`, where in the sorted list would `email` end up?

**Task 1.** Write the staff e-mail addresses, lower case and sorted, without the header, into `/root/answers/emails`. The first line is the whole pipeline, with `>` sending its result into the answer file; the second shows the file:

```bash on:srv1
tail -n +2 /srv/data/staff.csv | cut -d, -f3 | tr 'A-Z' 'a-z' | sort > /root/answers/emails
cat /root/answers/emails
```

### What happened

Six addresses, from `alice.moreau@example.net` to `fatima.haddad@example.net`, all lower case: one per staff member.

Without `tail -n +2`, `email` would have sorted between `dana.kowalski` and `emil.larsen`, a junk line hidden in the middle of the list.

Lower case matters because `sort` and `uniq` compare exactly: `Alice@` and `alice@` would count as two people.

```quiz
question: "Why does tail -n +2 staff.csv | cut -d, -f3 need tail at all, when cut could take the file name itself?"
choices:
  - text: "To drop the header line, which cut would print as email"
    correct: true
    why: "cut handles every line the same; it has no idea the first one is a header."
  - text: "Because cut can't read a file"
    why: "cut reads files; the first See it command did."
  - text: "To make the lines shorter for cut"
    why: "tail -n +2 only changes where the output starts, not the lines."
```

<details class="deeper"><summary>Going deeper: where tr, sort and uniq came from</summary>

**tr, sort and uniq.** tr is one of the oldest filters: McIlroy lists it as his own, from the Fourth Edition ([McIlroy, 1987](https://mcilroy.cs.dartmouth.edu/reader.pdf)). sort and uniq come from the early research editions of Unix. McIlroy lists them among the utilities Thompson and Ritchie wrote ([McIlroy, 1987](https://mcilroy.cs.dartmouth.edu/reader.pdf)).

</details>

## Part 2 — Counting and ranking: sort, uniq -c and head

### The idea

"Who sent the most requests?" is a very common question to ask of a log. The answer is a pipeline you will type for the rest of your career, in five steps:

1. take the field (the client address);
2. sort, so equal values sit together;
3. count each run of equal values;
4. sort the counts, biggest first;
5. keep the top.

### How it works

`uniq` only compares each line with the one before it (GNU Coreutils manual). That is why it needs sorted input. Unsorted, the same address appears in several separate runs, and each run is counted on its own. `uniq -c` puts the count in front of each line.

POSIX states the rule plainly: "Repeated lines in the input shall not be detected if they are not adjacent", and it names sort as the way to make them adjacent ([POSIX, uniq](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/uniq.html)). The standard doesn't say why uniq was designed this way. The lesson's own reading of what the design buys is this: uniq only ever has to remember one line, the previous one, so it starts printing at once and works on input of any length. The cost is the separate sort, which has to read everything first.

McIlroy recalls that sort "originally sorted in core", in memory, until "pressure of real use soon forced it to spill to disk" ([McIlroy, 1987](https://mcilroy.cs.dartmouth.edu/reader.pdf)). GNU sort has options for both ends of that trade: its -T option names the directory "for temporaries", and -S sets the size of its main memory buffer ([sort(1)](https://manpages.debian.org/trixie/coreutils/sort.1.en.html)).

Watch it go wrong. `cut -d' ' -f1` takes field 1, the client address, with a space as the delimiter (`' '` is a space in quotes). `head -n 5` keeps five lines:

```bash on:srv1
cut -d' ' -f1 /srv/logs/access.log | uniq -c | head -n 5
```

```text
      3 198.51.100.23
      3 192.0.2.44
      6 203.0.113.9
      3 198.51.100.23
      3 198.51.100.77
```

Each line is a count, then an address. `198.51.100.23` appears twice, with 3 each time: it sent three requests, then others came in between, then it sent three more.

The second trap is in `sort` itself. It orders lines as text by default, character by character, so `100` sorts before `9` (because `1` comes before `9`). `sort -n` compares them as numbers, and `-r` reverses the order. `printf '10\n9\n100\n'` prints three lines, 10, 9 and 100, to sort:

```bash on:srv1
printf '10\n9\n100\n' | sort
printf '10\n9\n100\n' | sort -n
```

```text
10
100
9
9
10
100
```

The first three lines are the text order, the last three the number order.

"Text order" itself depends on the locale, the system's language settings. GNU sort's manual page carries a warning in capitals: "The locale specified by the environment affects sort order. Set LC_ALL=C to get the traditional sort order that uses native byte values" ([sort(1)](https://manpages.debian.org/trixie/coreutils/sort.1.en.html)). POSIX requires this: sort compares "using the collating sequence of the current locale" ([POSIX, sort](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sort.html)).

The same pipeline can therefore order names differently on two servers with different language settings. When a result must be the same everywhere, as in a report compared from day to day, set the locale explicitly.

<details class="deeper"><summary>Going deeper: sorting a file into itself</summary>

Lab shell-text-streams showed that a single greater-than empties its file before the command starts. So sorting a file into a redirection to the same file leaves it empty: the shell empties it before sort reads a line. McIlroy recalls that sort "did retain an output-naming convention because it was so often used to sort a file in place, which couldn't be done with" a redirection ([McIlroy, 1987](https://mcilroy.cs.dartmouth.edu/reader.pdf)). That option is -o, and POSIX still says its file "can be the same as one of the input files" ([POSIX, sort](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sort.html)).

</details>

```show
title: "The shape of the data after each stage"
text: "Step through cut -d' ' -f1 | sort | uniq -c | sort -rn | head -n 1 on the access log, and what a skipped sort does."
simplifies: "Each row says how many lines leave a stage and quotes what this lab printed; the 25 addresses themselves are not listed. Each sort reads everything before it writes."
scene:
  type: table
  from: "shell-text-filters, the uniq -c, sort -rn and head output on srv1 (README, Part 2)"
tables:
  "what leaves each stage":
    columns: [stage, lines out, looks like]
    rows: []
simulate:
  - caption: "cut keeps field 1, the client address, of each of the 25 lines: one address per request, in the order the requests came."
    tables: {"what leaves each stage": {set: [["cut -d' ' -f1", "25", "one address per request"]]}}
  - caption: "Skip the sort and uniq -c counts runs, not addresses: 198.51.100.23 shows up twice, with 3 each time, because others came in between."
    tables: {"what leaves each stage": {set: [["uniq -c, no sort", "5 or more", "198.51.100.23: 3, later 3"]]}}
    mark: {"what leaves each stage": {"uniq -c, no sort": bad}}
  - caption: "With sort first, equal addresses sit side by side, still 25 lines. uniq -c then folds each run into one line with its count in front: one line per client, 4 in all."
    tables: {"what leaves each stage": {set: [["sort", "25", "equal addresses together"], ["sort | uniq -c", "4", "a count, then an address"]]}}
    mark: {"what leaves each stage": {"uniq -c, no sort": muted, "sort | uniq -c": info}}
  - caption: "sort -rn orders those 4 lines by their leading number, biggest first (-n numbers, -r reversed): 9, 7, 6, 3."
    tables: {"what leaves each stage": {set: [["sort -rn", "4", "9 198.51.100.23 first"]]}}
    mark: {"what leaves each stage": {"sort | uniq -c": null, "sort -rn": info}}
  - caption: "head -n 1 keeps the first line only: the top client, 198.51.100.23, with 9 requests."
    tables: {"what leaves each stage": {set: [["head -n 1", "1", "9 198.51.100.23"]]}}
    mark: {"what leaves each stage": {"sort -rn": null, "head -n 1": ok}}
```

In the card's table, `lines out` is how many lines leave each stage. The row without `sort` shows the trap from above: `head -n 5` already printed five lines, so there are at least five runs for four clients.

**Predict.** The scanner, `203.0.113.9`, sent six requests in a burst. Is it the top client?

**Task 2.** Find the address that sent the most requests, and write it (the address only) into `/root/answers/top-client`.

The command runs the ranking pipeline without `head`, so you see every client. Your answer is the address at the top of the ranking.

```bash on:srv1
cut -d' ' -f1 /srv/logs/access.log | sort | uniq -c | sort -rn
```

Type your answer line yourself, your answer in place of `ADDRESS`: `echo ADDRESS > /root/answers/top-client`

### What happened

```text
      9 198.51.100.23
      7 203.0.113.9
      6 192.0.2.44
      3 198.51.100.77
```

Four clients, 25 requests in all (9 + 7 + 6 + 3). `198.51.100.23`, an ordinary shopper, sent 9. The scanner sent 7: six 404s and one redirect (status `301`).

"Most requests" is not "most suspicious". The question decides the pipeline, and a ranking only answers the question you asked. Change `-f1` to another field and the same pipeline ranks paths, status codes or browsers.

```quiz
question: "cut -d' ' -f1 access.log | uniq -c | sort -rn shows 198.51.100.23 three times. What is missing?"
choices:
  - text: "A sort before uniq -c, so equal addresses are next to each other"
    correct: true
    why: "uniq compares each line only with the previous one, so separate runs are counted separately."
  - text: "The -u option on uniq"
    why: "uniq -u prints only lines that are not repeated; it still needs sorted input."
  - text: "Nothing: the address made three separate visits"
    why: "The count is of requests; the repeats are an artifact of unsorted input."
```

## Part 3 — Rewriting lines: sed

### The idea

The supplier who maintains the shop wants the access log to debug a problem. But the client addresses are personal data.

A common compromise is to blank out the last number of each IPv4 (Internet Protocol version 4) address: `198.51.100.23` becomes `198.51.100.0`. The supplier can still see that requests came from the same network, but not which single machine sent them. Every line needs the same edit, which is the job of `sed`, the stream editor.

### How sed works

`sed` reads one line at a time into a working area called its **pattern space**. It runs its script on that line, prints the result, and moves on to the next line (GNU sed manual). It never loads the whole file, so it works on logs of any size.

That design answers a problem from the early days: the interactive editor of the time, ed, loaded the whole file into memory ([Wikipedia, grep](https://en.wikipedia.org/wiki/Grep)). sed's substitute syntax comes from ed too ([Wikipedia, sed](https://en.wikipedia.org/wiki/Sed)), which is why the s command in sed, ed and vim looks the same.

POSIX describes the cycle in one sentence: sed "cyclically shall append a line of input, less its terminating newline character, into the pattern space". It also defines a second area, the **hold space**, which some commands use "to save all or part of the pattern space for subsequent retrieval", so a script can carry text from one line to a later one ([POSIX, sed](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sed.html)).

The script is one or more commands. Each command can have an **address** in front, which says which lines it applies to: a line number, a range of lines, or a regex. With no address, the command applies to every line.

| Script | Does |
|---|---|
| `s/regex/replacement/` | substitutes the first match on each line |
| `s/regex/replacement/g` | every match on each line |
| `-n '7,9p'` | `-n` turns off the automatic print; `p` prints lines 7 to 9 |
| `-n '/09:07:/,/09:08:/p'` | from the first line matching one regex to the next line matching the other |
| `'/^#/d'` | deletes the lines that match |
| `-E` | the regex is ERE, as in `grep -E` |
| `\1` in the replacement | what the first `( )` group matched |

Read `s/0/X/` as "substitute: find `0`, put `X` in its place". The slashes separate the parts.

The three commands below each show one idea:

- `s/0/X/` changes only the first `0` on each line;
- `s/0/X/g` changes every `0` (`g` for global);
- `-n '/09:07:/,/09:08:/p'` prints from the first line containing `09:07:` to the next line containing `09:08:`, and nothing else; `cut -c1-60` shortens the lines to fit.

```bash on:srv1
sed 's/0/X/' /srv/logs/access.log | head -n 1
sed 's/0/X/g' /srv/logs/access.log | head -n 1
sed -n '/09:07:/,/09:08:/p' /srv/logs/access.log | cut -c1-60
```

```text
198.51.1X0.23 - - [14/Dec/2026:09:00:02 +0000] "GET / HTTP/1.1" 200 5120 "-" "Mozilla/5.0"
198.51.1XX.23 - - [14/Dec/2X26:X9:XX:X2 +XXXX] "GET / HTTP/1.1" 2XX 512X "-" "Mozilla/5.X"
198.51.100.77 - - [14/Dec/2026:09:07:00 +0000] "GET / HTTP/1
198.51.100.77 - - [14/Dec/2026:09:07:02 +0000] "GET /product
198.51.100.77 - - [14/Dec/2026:09:07:05 +0000] "GET /search?
192.0.2.44 - - [14/Dec/2026:09:08:20 +0000] "GET /checkout H
```

Line 1 of the output has one `X`, in the address. Line 2 has an `X` for every zero. The last four lines are the range: three requests at 09:07, and the range stops at the first line with 09:08.

`sed` writes to stdout and leaves the file alone. `sed -i` edits the file in place instead; use it only once the output is right.

In-place editing is not part of the standard. The POSIX sed page lists only the -E, -e, -f and -n options; -i is a GNU addition, which its manual page says edits files in place and makes a backup if you give it a suffix ([sed(1)](https://manpages.debian.org/trixie/sed/sed.1.en.html)). A script that relies on it may fail on a system whose sed is not GNU's.

The -E option, by contrast, is now standard: the 2024 edition of POSIX (Issue 8) added it, so a script can choose extended instead of basic regular expressions ([POSIX, sed](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sed.html)).

The task's script is longer. Here is `s/^([0-9]+\.[0-9]+\.[0-9]+)\.[0-9]+ /\1.0 /`, piece by piece:

| Piece | Means |
|---|---|
| `^` | at the start of the line |
| `([0-9]+\.[0-9]+\.[0-9]+)` | a group: number, dot, number, dot, number (`198.51.100`) |
| `\.[0-9]+` | a dot and the last number (`.23`) |
| a space | the space after the address, so the match is the whole first field |
| `\1.0 ` | the replacement: what the group matched, then `.0` and a space |

```show
title: "sed rewrites one line in its pattern space"
text: "Step through s/^([0-9]+\\.[0-9]+\\.[0-9]+)\\.[0-9]+ /\\1.0 / on the first line of the log."
simplifies: "One line is shown; sed repeats the same cycle for each of the 25 lines."
stage:
  nodes:
    log: {at: [60, 130], icon: "📄", label: "access.log"}
    sed: {at: [300, 130], icon: "✎", label: "sed -E"}
    out: {at: [540, 130], icon: "📄", label: "access-anon.log"}
  links:
    - log-sed
    - sed-out
tables:
  "pattern space":
    columns: [step, content]
    rows: []
simulate:
  - caption: "sed reads line 1 into its pattern space."
    send: [{from: log, to: sed, label: "line 1", color: "#1c7ed6"}]
    tables: {"pattern space": {set: [["read", "198.51.100.23 - - [14/Dec/2026:09:00:02 …"]]}}
  - caption: "The regex matches from the start: the group ( ) captures 198.51.100, then \\. and [0-9]+ take .23, then the space."
    tables: {"pattern space": {set: [["match", "group 1 = 198.51.100, whole match = 198.51.100.23 + space"]]}}
  - caption: "The whole match is replaced by \\1.0 and a space: the captured group, then .0. The rest of the line is untouched."
    tables: {"pattern space": {set: [["after s", "198.51.100.0 - - [14/Dec/2026:09:00:02 …"]]}}
  - caption: "At the end of the script sed prints the pattern space and starts again with line 2."
    send: [{from: sed, to: out, label: "line 1, rewritten", color: "#2b8a3e"}]
```

**Predict.** Some day a client will connect over IPv6 (Internet Protocol version 6), and its line will start with an address such as `2001:db8::7`. What will the command do to that line? And what would a version without the `^` and the final space do?

**Task 3.** Write an anonymized copy of the access log, with the last number of every client address set to 0 and nothing else changed, into `/root/answers/access-anon.log`. The three lines:

1. run `sed -E` with the script above, and save the result in the answer file;
2. show its first three lines;
3. compare the original and the copy with `diff`, and show the first four lines of the comparison.

```bash on:srv1
sed -E 's/^([0-9]+\.[0-9]+\.[0-9]+)\.[0-9]+ /\1.0 /' /srv/logs/access.log > /root/answers/access-anon.log
head -n 3 /root/answers/access-anon.log
diff /srv/logs/access.log /root/answers/access-anon.log | head -n 4
```

### What happened

The first of the three rewritten lines:

```text
198.51.100.0 - - [14/Dec/2026:09:00:02 +0000] "GET / HTTP/1.1" 200 5120 "-" "Mozilla/5.0"
```

Every line now starts with an address ending in `.0`, and the rest of each line is as it was. `diff` agrees that every line changed: its first line, `1,25c1,25`, means lines 1 to 25 were changed (`c`) into lines 1 to 25 of the copy. With `head -n 4` you then see only the first three original lines, marked `<`; the rewritten ones, marked `>`, come later in `diff`'s output. Compare them with the `head -n 3` output above: only the first field differs.

The `^` and the final space tie the match to the whole first field. Without them, `sed` looks for the first number-dot-number-dot-number-dot-number anywhere on the line. Here is a made-up IPv6 line with an IPv4 address in its referrer. The first line below is what the task's command prints (unchanged); the second is what the version without `^` and the space prints:

```text
2001:db8::7 - - [14/Dec/2026:09:20:00 +0000] "GET / HTTP/1.1" 200 5120 "http://192.0.2.7/" "Mozilla/5.0"
2001:db8::7 - - [14/Dec/2026:09:20:00 +0000] "GET / HTTP/1.1" 200 5120 "http://192.0.2.0/" "Mozilla/5.0"
```

The anchored command left the line alone, so the client address stays visible: an IPv6 log needs its own rule. The unanchored one changed the referrer instead, and still left the client visible.

<details class="deeper"><summary>Going deeper: the same script in basic syntax</summary>

In basic regular expressions, the group's parentheses need backslashes and there is no `-E`. `+` has no special meaning in standard basic syntax, so this version uses `*` (zero or more) instead: `sed 's/^\([0-9]*\.[0-9]*\.[0-9]*\)\.[0-9]* /\1.0 /'`.

</details>

```quiz
question: "What does sed 's/0/X/' change in a line that contains ten zeros?"
choices:
  - text: "Only the first zero"
    correct: true
    why: "Without the g flag, s replaces the first match on each line."
  - text: "All ten zeros"
    why: "That needs s/0/X/g."
  - text: "Nothing until you add -i"
    why: "sed prints the changed line at once; -i only decides whether the file itself is rewritten."
```

<details class="deeper"><summary>Going deeper: where sed came from</summary>

**sed.** McIlroy recalls that grep was born when Thompson was asked how to search "a file that was too big for the editor". The success of grep "suggested other utilities", among them gres, for global substitution, which "evolved into the stream editor sed" by Lee McMahon, in the Seventh Edition ([McIlroy, 1987](https://mcilroy.cs.dartmouth.edu/reader.pdf)). Wikipedia dates McMahon's work to 1973 to 1974 at Bell Labs ([Wikipedia, sed](https://en.wikipedia.org/wiki/Sed)).

</details>

## Part 4 — Computing with fields: awk

### The idea

"How much data did the shop serve to successful requests?" needs arithmetic: pick the lines with status 200, add up their byte counts. `cut` can pick a field but can't add. `grep` can pick lines but can't read a field. `awk` does both.

`awk` is a small programming language built for exactly this: lines split into fields, a condition, an action.

Its name is its authors' initials. One of them, Brian Kernighan, is reported as saying that one goal was a tool that would "easily manipulate both numbers and strings" ([Wikipedia, AWK](https://en.wikipedia.org/wiki/AWK)). That goal is the gap this Part fills: cut and grep handle text, but neither can add.

### How awk works

An awk program is a list of `condition { action }` pairs. For each input line, awk:

1. splits the line into fields `$1`, `$2`, … at runs of blanks (or at the delimiter you give with `-F`);
2. sets `NF` to the number of fields and `NR` to the line number;
3. runs each action whose condition is true for that line.

A pair with no condition runs on every line. `END { … }` runs once, after the last line. Variables need no declaring and start at zero. Put the whole program in single quotes, so the shell leaves the `$` signs alone. (POSIX standard for awk; gawk manual.)

Three rules from the POSIX standard explain why such short programs work, and each one saves you a line of code ([POSIX, awk](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html)):

- **Fields split at runs of blanks.** With the default separator, awk will "skip leading and trailing" blanks, so the extra spaces in front of a count from uniq don't create an empty field 1.
- **An unset variable is both 0 and empty.** "An uninitialized value shall have both a numeric value of zero and a string value of the empty string", which is why a sum needs no starting value.
- **Comparisons follow the data.** "The types of the operands determine whether a string or numeric comparison is performed." A field that looks like a number, such as a status code, is compared as a number.

The three commands below:

- `'{print $1, $9, $10}'`: no condition, so on every line print fields 1, 9 and 10 (address, status, bytes); `head -n 3` keeps three lines.
- `'$9 == 404 {n++} END {print n}'`: on lines whose field 9 is 404, add one to `n` (`n++`); at the end, print `n`.
- `-F, 'NR > 1 {print $4}'`: split at commas; from line 2 on (skipping the header), print field 4, the office. The rest of the pipeline counts each office and ranks them, as in Part 2.

```bash on:srv1
awk '{print $1, $9, $10}' /srv/logs/access.log | head -n 3
awk '$9 == 404 {n++} END {print n}' /srv/logs/access.log
awk -F, 'NR > 1 {print $4}' /srv/data/staff.csv | sort | uniq -c | sort -rn
```

```text
198.51.100.23 200 5120
198.51.100.23 200 1830
198.51.100.23 200 14045
7
      3 Paris
      1 Warsaw
      1 Oslo
      1 Lagos
```

The first three lines are address, status and bytes. `7` is the number of 404s, the same answer `grep -c '" 404 '` gave in `shell-text-regex`. The last four lines say three staff work in Paris and one each in Warsaw, Oslo and Lagos: six people.

`$9 == 404` compares a field, not the line, so it can't be fooled by `/promo/404-sale` the way a plain `grep 404` was.

<details class="deeper"><summary>Going deeper: which awk</summary>

Debian's `awk` is `mawk` 1.3.4, a fast implementation of the POSIX language; everything in this lab works the same in GNU awk (gawk).

</details>

```show
title: "awk keeps a running sum across lines"
text: "Step through awk '$9 == 200 {sum += $10} END {print sum}': field 9 is the status, field 10 the bytes."
simplifies: "The first three lines and one 404 are drawn; the other lines are tested the same way. The running sums come from adding this lab's byte counts with python3."
scene:
  type: table
  from: "shell-text-filters, awk on the access log on srv1 (README, Part 4 and Task 4)"
tables:
  "awk's view, line by line":
    columns: [line, "status ($9)", "bytes ($10)", "is it 200?", running sum]
    rows: []
simulate:
  - caption: "awk splits line 1 at the blanks. Its status, field 9, is 200, so the action adds field 10, 5120, to sum, which started at 0."
    tables: {"awk's view, line by line": {set: [["1", "200", "5120", "yes", "5120"]]}}
    mark: {"awk's view, line by line": {"1": ok}}
  - caption: "Lines 2 and 3 are 200s too: 1830 and 14045 bytes. sum keeps its value from line to line."
    tables: {"awk's view, line by line": {set: [["2", "200", "1830", "yes", "6950"], ["3", "200", "14045", "yes", "20995"]]}}
    mark: {"awk's view, line by line": {"1": null, "2": ok, "3": ok}}
  - caption: "A 404 from the scanner: the condition is false, so its 512 bytes are not added. There are seven such lines."
    tables: {"awk's view, line by line": {set: [["a scanner line", "404", "512", "no", "unchanged"]]}}
    mark: {"awk's view, line by line": {"2": null, "3": null, "a scanner line": muted}}
  - caption: "After the last of the 25 lines, END runs once and prints the total: 58049 bytes over 13 successful requests."
    tables: {"awk's view, line by line": {set: [["END", "", "", "13 were 200", "58049"]]}}
    mark: {"awk's view, line by line": {"a scanner line": null, "END": ok}}
```

In the card's table, `running sum` is the value of `sum` after each line. `sum += $10` means "add field 10 to `sum`".

**Predict.** `awk '/404/ {s += $10} END {print s}'` and `awk '$9 == 404 {s += $10} END {print s}'` look alike. Will they print the same number?

**Task 4.** Add up the bytes the shop sent in responses with status 200, and write the total into `/root/answers/bytes-200`. The first line prints the total; the second saves it:

```bash on:srv1
awk '$9 == 200 {sum += $10} END {print sum}' /srv/logs/access.log
awk '$9 == 200 {sum += $10} END {print sum}' /srv/logs/access.log > /root/answers/bytes-200
```

### What happened

The total is 58049 bytes over 13 successful requests.

A condition can be a regex too, written between slashes: `/404/`. But a regex condition looks at the whole line. So `awk '/404/ {s += $10} END {print s}'` prints 28653, not the 3584 the field test gives (seven 404s of 512 bytes each). The regex also counts every line that has `404` anywhere: the logo (in its byte count), the sale page and the chair and help pages (in their paths), and the cart request whose referrer is the sale page.

<details class="deeper"><summary>Going deeper: per-client sums and live logs</summary>

Arrays make per-key sums just as short. `b[$1] += $10` keeps one total per client address; the `END` loop prints each: `awk '{b[$1] += $10} END {for (ip in b) print b[ip], ip}' access.log | sort -rn` totals bytes per client.

`tail -f`, from lab `shell-first-steps-files-and-pipes`, feeds the same pipelines with a live log: `tail -f access.log | awk '$9 >= 500'` prints server errors as they happen. `tail -F` keeps following when the log is rotated and a new file takes its name (GNU Coreutils manual).

</details>

```quiz
question: "Why does awk '$9 == 200' get the status right when grep 200 does not?"
choices:
  - text: "awk compares one field, so 200 elsewhere on the line doesn't count"
    correct: true
    why: "$9 is the ninth blank-separated field, the status in this format; grep looks at the whole line."
  - text: "awk ignores the paths in a log"
    why: "awk knows nothing about logs; it splits fields, and the path just happens to be $7."
  - text: "awk reads numbers and grep reads text"
    why: "Both read text; awk compares the field as a number because it looks like one."
```

<details class="deeper"><summary>Going deeper: where awk came from</summary>

**awk.** McIlroy lists awk as "a pattern-directed file-processing language" by Alfred Aho, Peter Weinberger and Brian Kernighan, in the Seventh Edition, and notes that Weinberger "boasts the middle initial of awk" ([McIlroy, 1987](https://mcilroy.cs.dartmouth.edu/reader.pdf)). Wikipedia gives 1977 as the first release ([Wikipedia, AWK](https://en.wikipedia.org/wiki/AWK)).

The language you use today is a later, larger version. The POSIX standard says its description "is based on the new awk", the version described in the authors' book The AWK Programming Language ([POSIX, awk](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html)).

</details>

## Summary

- A filter reads lines on its standard input, does one job on them, and writes the result on its standard output. Pipes join filters into a pipeline, which you build and check one stage at a time.
- You took one column from a comma-separated file with cut, made it lower case with tr, and dropped the header with tail. cut knows nothing of quotes, so a field that contains the delimiter breaks it.
- uniq compares each line only with the one before it, so sort first. You ranked the shop's clients by sorting, counting each run, and sorting the counts as numbers.
- sort orders lines as text unless you ask for numbers, and the text order depends on the locale.
- sed runs the same script on every line in turn. You blanked the last number of each client address with a substitution, and tied the pattern to the first field so that nothing else could change.
- awk splits each line into fields and runs an action where a condition is true. You added up the bytes of the successful requests.
- A test on one field is safer than a pattern on the whole line, because the same digits can appear in a path, a byte count or a referrer.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Filter | A program that reads text on standard input, changes it, and writes it on standard output | A filter, and why there are so many |
| Pipeline | A chain of programs, each passing its output to the next | A filter, and why there are so many |
| Field | One column of a line | Lines, fields and delimiters |
| Delimiter | The character that separates one field from the next | Lines, fields and delimiters |
| Header | A first line that names the columns and is not data | Lines, fields and delimiters |
| Run | A group of equal lines next to each other, which uniq folds into one | Part 2 |
| Locale | The system's language settings, which decide the text order | Part 2 |
| Pattern space | The working area where sed holds the current line | Part 3 |
| Hold space | sed's second area, which carries text from one line to a later one | Part 3 |
| Address (sed) | The line number, range or regex in front of a command that says which lines it applies to | Part 3 |
| Condition and action | The two halves of an awk rule: when to act, and what to do | Part 4 |
| `END` block | The awk action that runs once, after the last line | Part 4 |

## Verify

```console
labctl check shell-text-filters
```

The **Checks** panel runs the same checks.

## Security lens

Run these in `/srv/logs`, or give `access.log` its full path.

- Blanking the last number of an address is a weak disguise: other fields (times, paths, the browser string) can still point to a person. Treat an "anonymized" log as personal data unless you removed more.
- `sed -i` rewrites a file at a keystroke, and so does sending the output of `awk` over an existing file with a redirection. Run the command to stdout first, compare with `diff`, and keep a copy (`sed -i.bak` keeps one).
- The ranking pipeline is a detector: `awk '$9 == 404 {print $1}' access.log | sort | uniq -c | sort -rn | head` names the clients probing for files that don't exist.
- A ranking is only as repeatable as its sort. sort follows the locale, so a detector that ranks names on one server may order them differently on another; set the locale in the script that runs it, as GNU sort's own warning advises.
- Fields come from clients. A crafted path or browser string can contain spaces and quotes that shift `awk`'s field numbers on that one line; check `NF` (`awk '{print NF}' access.log | sort -u`) before trusting `$9`.

## Further consideration

1. The staff list may one day hold a name such as `Smith, Jo`, with a comma in quotes. Which of the tools in this lab would split it wrongly, and what would you use instead?
2. `sort` must read everything before it writes anything. What does that mean for a pipeline over a log of many gigabytes, and for one that starts with `tail -f`?

## Reference

- [GNU Coreutils manual, `cut` invocation](https://www.gnu.org/software/coreutils/manual/html_node/cut-invocation.html): `-d`, `-f`, `-c` (Part 1)
- [GNU Coreutils manual, `tr` invocation](https://www.gnu.org/software/coreutils/manual/html_node/tr-invocation.html): sets, ranges, classes, `-d`, `-s`, reading stdin only (Part 1)
- [GNU Coreutils manual, `sort` invocation](https://www.gnu.org/software/coreutils/manual/html_node/sort-invocation.html) and [`uniq` invocation](https://www.gnu.org/software/coreutils/manual/html_node/uniq-invocation.html): `-n`, `-r`, `-u`, `-t`, `-k`; uniq comparing only adjacent lines (Part 2)
- [GNU Coreutils manual, `head`](https://www.gnu.org/software/coreutils/manual/html_node/head-invocation.html), [`tail`](https://www.gnu.org/software/coreutils/manual/html_node/tail-invocation.html) and [`wc`](https://www.gnu.org/software/coreutils/manual/html_node/wc-invocation.html): `-n`, `-n +N`, `-f`, `-F` (Concepts, Part 4)
- [GNU sed manual](https://www.gnu.org/software/sed/manual/sed.html): the pattern space cycle, addresses and ranges, `s` with `g` and `\1`, `-n`, `p`, `d`, `-E`, `-i` (Part 3)
- [GNU Diffutils manual, Normal format](https://www.gnu.org/software/diffutils/manual/html_node/Normal.html): the `1,25c1,25` line and the `<` and `>` markers (Part 3)
- [POSIX awk](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html) and [The GNU Awk User's Guide](https://www.gnu.org/software/gawk/manual/gawk.html): patterns and actions, fields, `NF`, `NR`, `-F`, `END`, arrays; the standard's basis in the new awk, default field splitting, uninitialized values and comparison rules (Part 4, Part 4 Going deeper)
- [mawk(1)](https://manpages.debian.org/trixie/mawk/mawk.1.en.html): Debian's default awk (Part 4)
- [RFC 4180](https://www.rfc-editor.org/rfc/rfc4180.html): the CSV format, header line and quoted fields (Concepts, Further consideration)
- M. D. McIlroy, "A Research UNIX Reader: Annotated Excerpts from the Programmer's Manual, 1971-1986", AT&T Bell Laboratories Computing Science Technical Report 139, 1987, [PDF](https://mcilroy.cs.dartmouth.edu/reader.pdf): the stream-transformation model, tr, sort and uniq authorship and editions, sort spilling to disk and keeping its output option, the incongruous conventions bug note, grep and gres leading to sed, awk's authors (Concepts, Part 2, Introduction, Going deeper folds)
- [Wikipedia, Unix philosophy](https://en.wikipedia.org/wiki/Unix_philosophy): the 1978 Bell System Technical Journal foreword's rules, as cited there; checked against the foreword itself on the [Internet Archive](https://archive.org/stream/bstj57-6-1899/bstj57-6-1899_djvu.txt) (Concepts)
- [Wikipedia, grep](https://en.wikipedia.org/wiki/Grep), [sed](https://en.wikipedia.org/wiki/Sed) and [AWK](https://en.wikipedia.org/wiki/AWK): ed loading the whole file, McMahon's dates and sed's ed syntax, awk's 1977 release and Kernighan's goal, each cited there (Parts 3 and 4, Part 3 and Part 4 Going deeper)
- [POSIX, cut](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/cut.html) and [POSIX, tr](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/tr.html): lines without a delimiter passed through unless -s; the System V and BSD range forms, collation order and character classes (Part 1)
- [POSIX, uniq](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/uniq.html) and [POSIX, sort](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sort.html): only adjacent repeats detected; collation by locale; an output file that may be an input file (Part 2)
- [sort(1), Debian trixie](https://manpages.debian.org/trixie/coreutils/sort.1.en.html): the locale warning, -T and -S (Part 2, Security lens)
- [POSIX, sed](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sed.html) and [sed(1), Debian trixie](https://manpages.debian.org/trixie/sed/sed.1.en.html): the cycle and hold space, the standard options, -E in Issue 8; GNU -i and its backup suffix (Part 3)
