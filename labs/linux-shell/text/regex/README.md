# Regular expressions with grep

## Introduction

**What it is, and the problem.** A plain word search finds too much or too little. "Status 404" is not the same as "the characters 404 somewhere on the line", and a log of thousands of lines hides the few you need among many near misses. A **regular expression** is a small pattern language for describing exactly the text you want: where on the line it sits, which characters may appear, and how many times. This lab writes such patterns for `grep`, against a web server's log, a Secure Shell (SSH) log and a tree of configuration files.

**Where it came from.** Regular expressions began as mathematics. Wikipedia dates them to 1951, when the mathematician Stephen Cole Kleene described regular languages, and credits Ken Thompson with building Kleene's notation into the editor QED to match patterns in text files ([Wikipedia, Regular expression](https://en.wikipedia.org/wiki/Regular_expression)). Russ Cox, in his history of regex engines, points to Thompson's 1968 paper in the Communications of the Association for Computing Machinery (ACM) and traces the notation through ed, in the First Edition of Unix (1971), to grep, in the Fourth Edition (1973) ([Cox, 2007](https://swtch.com/~rsc/regexp/regexp1.html)).

**Where this lab fits.** This is lab 2 of four in the series `shell-text`, after `shell-text-streams`. It makes the plain `grep` of `shell-first-steps-files-and-pipes` precise. The next lab, `shell-text-filters`, uses the same patterns in `sed` and `awk` to reshape the lines you find, and `shell-text-editing` searches with them inside vim.

## Before you start

- `shell-first-steps-files-and-pipes`: `grep`, `-i`, `-v`, `-c`, `-n`, `sort`, `uniq`.
- `shell-text-streams`: redirection into a file, pipes.
- shell-files-expansion: globs such as *, and single quotes.

This is lab 2 of a series of four.

## Scenario

The shop's web server, `web1`, was probed overnight, and its logs were copied to `srv1` under `/srv/logs` for you to read. Last lab you steered output into files; now you find the lines that matter in them.

A plain word search finds too much or too little. So in this lab you describe the lines you want precisely, with regular expressions. At the end you search a whole tree of configuration files for a setting someone left on.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

Open a terminal on `srv1`; you are `root`.

> **What's real here.** `grep` and every command in this lab are the real programs a Debian server runs, so what you learn works on any Linux server. The text they read is staged. There is no `web1` in this lab: when the lab started, it wrote two short logs into `/srv/logs` (25 web requests and a few lines of a Secure Shell (SSH) log), in the same formats a real web server and SSH server write. The outside addresses in them come from ranges that Request for Comments (RFC) 5737 sets aside for documentation, so they belong to nobody.
>
> The six small files under `/srv/conf` and the shop's `/etc/shop/shop.conf` are configuration files no program reads here: changing them switches nothing on or off. A real server's logs are the same shape, only far longer, which is exactly when a precise pattern pays off.

## Concepts for this lab

### A pattern that describes text

`grep WORD` from lab `shell-first-steps-files-and-pipes` finds lines containing `WORD` anywhere. That is often not what you mean. "Status 404" is not the same as "the characters 404 somewhere on the line".

A **regular expression** (regex) is a small language for describing text. Think of telling a friend what to look for in a phone book: not "Smith", but "a name that starts with Mc". A regex can say "a quote, a space, three digits, a space", or "a line that starts with `debug`".

`grep` reads a file line by line. For each line, it tries the regex at every position, and prints the line if the regex **matches** (fits) somewhere in it. The name comes from a command in the early editor ed, g/re/p: globally, for a regular expression, print ([McIlroy, 1987](https://mcilroy.cs.dartmouth.edu/reader.pdf)).

### A regex is not a glob

Lab `shell-files-expansion` used `*` in file names to mean "any characters". That is a **glob**, and the shell expands it before the command runs. In a regex, `*` means something else: "the thing before me, repeated".

So always put a regex in single quotes. Single quotes stop the shell from touching the characters inside, and `grep` receives the pattern exactly as you typed it.

### The pieces

Most characters match themselves: the regex `cat` matches the three letters c, a, t in a row. A few characters are special:

| Piece | Matches | Example | Matches in the logs |
|---|---|---|---|
| `.` | any one character | `10.0.0.1` | also `10a0b0c1` |
| `\.` | a real dot | `10\.0\.0\.1` | only `10.0.0.1` |
| `^`, `$` | start, end of the line | `^203` | lines that begin with `203` |
| `[abc]`, `[0-9]` | one character from the set or range | `[45][0-9][0-9]` | `404`, `500` |
| `[^0-9]` | one character *not* in the set | `[^ ]` | anything but a space |
| `[[:digit:]]`, `[[:alnum:]]`, `[[:space:]]` | one character of a named class | `[[:alnum:]]` | a letter or a digit |
| `*` | the piece before, 0 or more times | `a*` | nothing, `a`, `aaa` |
| `+`, `?`, `{n,m}` | 1 or more; 0 or 1; n to m times | `colou?r` | `color`, `colour` |
| `(…)` | a group: what follows it applies to the whole group | `(ab){2}` | `abab` |

The square-bracket pieces are called **bracket expressions**: each one stands for exactly one character, chosen from the list inside. `^` and `$` are **anchors**: they match no character at all, only a place (the start or the end of the line).

A vertical bar between two alternatives means one or the other: `(root|admin)` matches `root` or `admin`.

The named classes, such as `[[:alnum:]]`, are part of the Portable Operating System Interface (POSIX) standard for regular expressions. They follow the system's **locale**, its language settings, to decide what counts as a letter or a space. That makes them safer than writing ranges such as `[a-zA-Z]` by hand.

The standard is frank about why. Twelve classes are defined in every locale: alnum, alpha, blank, cntrl, digit, graph, lower, print, punct, space, upper and xdigit. A range, by contrast, has a defined meaning only in the POSIX locale; in other locales "a range expression has unspecified behavior" ([POSIX, Regular Expressions](https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap09.html)).

The GNU grep manual page gives the practical result: in locales that sort characters in dictionary order, a range from a to d "is typically not equivalent to" the four letters a, b, c and d, and setting LC_ALL to C restores the traditional byte order ([grep(1)](https://manpages.debian.org/trixie/grep/grep.1.en.html)).

### Two dialects: basic and extended

POSIX defines two dialects of regex, and `grep` speaks both (GNU grep manual, "Basic vs Extended"). They describe the same things; the difference is which characters are special without a backslash.

| | Basic regular expressions (BRE) | Extended regular expressions (ERE) |
|---|---|---|
| How | `grep 'PATTERN'` | `grep -E 'PATTERN'` |
| `+ ? { } ( )` and the bar | ordinary characters; GNU grep gives them their special meaning when you put a backslash before each: `\+`, `\(` | special as written |
| Example | `grep 'user [a-z]\+ from'` | `grep -E 'user [a-z]+ from'` |

ERE needs fewer backslashes, so use `-E` whenever you need repetition or groups. `-F` is the opposite: no special characters at all, every character literal.

Why two dialects of one idea? They come from different programs. The basic form is the one ed and the first grep used. The extended form arrived with egrep, a later program by Al Aho ([McIlroy, 1987](https://mcilroy.cs.dartmouth.edu/reader.pdf)). The standard doesn't say why it kept both languages rather than one.

POSIX then folded the three programs into one. Its rationale says it "was the clear intention of the standard developers to consolidate the three greps into a single command", which is where -E and -F come from ([POSIX, grep](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/grep.html)). Debian's manual page says the separate egrep and fgrep commands "are deprecated upstream", kept only for backward compatibility ([grep(1)](https://manpages.debian.org/trixie/grep/grep.1.en.html)).

The backslash forms in basic syntax are a gray area of the standard. POSIX lists only the dot, the bracket, the backslash, the star, the caret and the dollar as special in BRE, and says it is "implementation-defined" whether a backslash before a question mark, plus or bar gives the ERE meaning or a literal character ([POSIX, Regular Expressions](https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap09.html)). GNU grep gives the ERE meaning; another grep may not. For a pattern that must work everywhere, use -E.

### The options you will use

| Option | Does |
|---|---|
| `-c` | prints the number of matching lines instead of the lines |
| `-o` | prints only the matched part, one per line |
| `-v` | inverts: prints the lines that do **not** match |
| `-i` | ignores upper and lower case |
| `-w` | matches only whole words: `-w admin` finds `/admin` but not `phpmyadmin` |
| `-n` | adds line numbers |
| `-r` | searches every file under a directory |
| `-l` | prints only the names of files with a match |

Options can be written together after one dash: `-rin` is `-r -i -n`.

grep also answers with its exit status, which is what a script tests. The manual page says it is "0 if a line is selected, 1 if no lines were selected, and 2 if an error occurred" ([grep(1)](https://manpages.debian.org/trixie/grep/grep.1.en.html)). So "found nothing" and "couldn't read the file" are different answers, and a script that only checks for zero treats both as "no match".

## Part 1 — Anchors and bracket expressions: match the field, not the text

### The idea

`/srv/logs/access.log` has one line per web request, in the "combined" log format web servers use (Apache web server documentation, Log Files). Fields are separated by spaces. Here is one line, then its fields in order:

```text
203.0.113.9 - - [14/Dec/2026:09:02:01 +0000] "GET /wp-login.php HTTP/1.1" 404 512 "-" "curl/8.5.0"
```

| Field | In the example | Means |
|---|---|---|
| client address | `203.0.113.9` | who asked |
| two dashes | `- -` | identity and user name, unknown here |
| time | `[14/Dec/2026:09:02:01 +0000]` | when, in Coordinated Universal Time (+0000) |
| the request, in quotes | `"GET /wp-login.php HTTP/1.1"` | the Hypertext Transfer Protocol (HTTP) method, the path asked for, the protocol version |
| **status code** | `404` | the server's answer |
| bytes | `512` | how much the server sent back |
| referrer, in quotes | `"-"` | the page that linked here (`-`: none) |
| user agent, in quotes | `"curl/8.5.0"` | the client program |

Status 404 means "not found". A scanner asking for files that don't exist leaves a trail of 404s, so counting them is a quick way to spot one. The trouble is that the digits `404` also turn up in paths and byte counts.

### See it

First, the naive search. `grep -c 404 FILE` counts the lines that contain `404` anywhere. The second line shows those lines themselves:

- `-n` puts each line's number in front, followed by a colon.
- `| cut -c1-100` keeps only the first 100 characters of each line, so long lines fit on the screen.

```bash on:srv1
grep -c 404 /srv/logs/access.log
grep -n 404 /srv/logs/access.log | cut -c1-100
```

```text
12
3:198.51.100.23 - - [14/Dec/2026:09:00:03 +0000] "GET /logo.png HTTP/1.1" 200 14045 "https://shop.ex
4:192.0.2.44 - - [14/Dec/2026:09:01:10 +0000] "GET /promo/404-sale HTTP/1.1" 200 3310 "-" "Mozilla/5
14:198.51.100.23 - - [14/Dec/2026:09:05:41 +0000] "GET /products/chair-404 HTTP/1.1" 200 4100 "https
25:192.0.2.44 - - [14/Dec/2026:09:14:00 +0000] "GET /help/error-404 HTTP/1.1" 200 1404 "-" "Mozilla/
```

The first line, `12`, is the count. Your screen then shows all 12 lines; only four of the misleading ones are printed above. Read them by their status field, the number after the closing quote: each is `200`, a success. Line 3 matched inside the byte count `14045`. Lines 4, 14 and 25 matched inside a path. (One more misleading line is on your screen: line 5, where `404` sits in the referrer `.../promo/404-sale`.)

What is special about the status is *where* it sits: right after the closing quote of the request and a space. So describe that place. The pattern `'" [45][0-9][0-9] '` reads, piece by piece:

| Piece | Matches |
|---|---|
| `"` | the closing quote of the request |
| a space | the space after it |
| `[45]` | one digit, 4 or 5 |
| `[0-9][0-9]` | two more digits, any |
| a space | the space before the byte count |

```bash on:srv1
grep -c '" [45][0-9][0-9] ' /srv/logs/access.log
grep '" 5[0-9][0-9] ' /srv/logs/access.log
```

```text
8
192.0.2.44 - - [14/Dec/2026:09:08:20 +0000] "GET /checkout HTTP/1.1" 500 640 "https://shop.example.net/cart" "Mozilla/5.0"
```

Status codes starting with 4 mean the client asked for something wrong; codes starting with 5 mean the server failed. So eight requests got an error status, and the second command shows the one server error: a `500` during checkout.

Two traps to remember from the pieces table. The anchors `^` and `$` pin a pattern to the start or end of a line, in the same way the quote and spaces pinned this one to the status field. And `.` means any character: `grep '10.0.0.1'` also matches `10a0b0c1`, so write `\.` for a real dot.

```show
title: "grep tries the pattern at every position of every line"
text: "Step through the naive search for 404, then a pattern that describes where the status sits."
simplifies: "Lines are cut to 100 characters (the last one by hand), and four of the twelve naive matches are shown, as in See it."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "shell-text-regex, GNU grep 3.11 on pyite/linux (README output)"}
simulate:
  - caption: "grep -c 404 counts the lines that contain the characters 404 anywhere: 12."
    run: {cmd: grep -c 404 /srv/logs/access.log, out: "12", hl: {"12": warn}}
  - caption: "Read the status field of each line, the number after the closing quote: every one of these is 200. grep found 404 in a byte count and in paths."
    run:
      cmd: grep -n 404 /srv/logs/access.log | cut -c1-100
      out: |
        3:198.51.100.23 - - [14/Dec/2026:09:00:03 +0000] "GET /logo.png HTTP/1.1" 200 14045 "https://shop.ex
        4:192.0.2.44 - - [14/Dec/2026:09:01:10 +0000] "GET /promo/404-sale HTTP/1.1" 200 3310 "-" "Mozilla/5
        14:198.51.100.23 - - [14/Dec/2026:09:05:41 +0000] "GET /products/chair-404 HTTP/1.1" 200 4100 "https
        25:192.0.2.44 - - [14/Dec/2026:09:14:00 +0000] "GET /help/error-404 HTTP/1.1" 200 1404 "-" "Mozilla/
      hl: {"14045": bad, "/promo/404-sale": bad, "chair-404": bad, "error-404": bad}
  - caption: "The status sits right after the closing quote and a space. '\" [45][0-9][0-9] ' describes that place, and grep tries it at every position of every line: 8 lines have an error status."
    run: {cmd: "grep -c '\" [45][0-9][0-9] ' /srv/logs/access.log", out: "8", hl: {"8": ok}}
  - caption: "The same place with a 5 in front finds the one server error: a 500 during checkout."
    run:
      cmd: "grep '\" 5[0-9][0-9] ' /srv/logs/access.log"
      out: '192.0.2.44 - - [14/Dec/2026:09:08:20 +0000] "GET /checkout HTTP/1.1" 500 640 "https://shop.example.…'
      hl: {"\" 500 ": ok}
```

**Predict.** How many requests really got a 404? Fewer than 12, but how many fewer?

**Task 1.** Count the requests that got status 404, and write the number into `/root/answers/count-404`. The first line prints the count so you can see it. The second runs the same command, and `>` sends its output into the answer file instead of the screen:

```bash on:srv1
grep -c '" 404 ' /srv/logs/access.log
grep -c '" 404 ' /srv/logs/access.log > /root/answers/count-404
```

### What happened

The answer is 7, not 12. The other five lines contained `404` somewhere else: in the byte count (line 3), in a path (lines 4, 14 and 25) or in the referrer (line 5).

Six of the seven came from `203.0.113.9`, asking for `/wp-login.php`, `/.env`, `/.git/config` and other files a careless site might expose. That is the scanner. The seventh was a real visitor asking for a lamp page that doesn't exist.

The pattern worked because it describes the field's surroundings, not just its digits. A pattern is only as good as your knowledge of the line's format. That is why the first step is always to read a few lines and see how they are built.

```quiz
question: "grep -c '^203.0.113.9' access.log counts the scanner's lines. Which line could it count by mistake?"
choices:
  - text: "A line starting 203.0.113.99 or 203x0y113z9"
    correct: true
    why: "Each . matches any character, and nothing after the 9 says the address ends there; '^203\\.0\\.113\\.9 ' is exact."
  - text: "A line with 203.0.113.9 in the middle, such as a referrer"
    why: "^ anchors the match to the start of the line, so the address must come first."
  - text: "None: the pattern is exact"
    why: "The dots are wildcards, and the address has no end marker."
```

How grep was born is told in `shell-first-steps-files-and-pipes`, Going deeper: where grep came from.

## Part 2 — Repetition, groups and grep -o: pull out what you need

### The idea

`/srv/logs/auth.log` holds `web1`'s log of Secure Shell (SSH) logins. Attackers guess user names. When a name doesn't exist on the server, the SSH server writes a line like this:

```text
Dec 14 03:11:40 web1 sshd[2230]: Invalid user test1 from 198.51.100.200 port 41002
```

Read left to right: the date and time, the host name, the program (`sshd`, the SSH server) with its process number in brackets, then the message.

The question is "which names did they try?". The answer is a *part* of each line, not the whole line. So you want `grep -o`, which prints only the matched part, and a pattern that says "the word after `Invalid user`".

### See it

The three commands below try the same pattern three ways:

- `user [a-z]+ from` means: `user`, a space, one or more lowercase letters, a space, `from`.
- In BRE (plain `grep`), `+` is an ordinary character, so the first command looks for a real plus sign and finds nothing.
- The second writes it the GNU BRE way, `\+`. The third uses ERE with `-E`.
- `| head -n 2` keeps the first two lines of each result, to save space.

```bash on:srv1
grep -o 'user [a-z]+ from' /srv/logs/auth.log
grep -o 'user [a-z]\+ from' /srv/logs/auth.log | head -n 2
grep -oE 'user [a-z]+ from' /srv/logs/auth.log | head -n 2
```

```text
user admin from
user admin from
user admin from
user admin from
```

The first command printed nothing. The second and third each printed the same two lines, so you see four in all.

Groups and alternation answer "this or that". The first command below looks for `Failed password for`, then either `root` or `admin`, then a space. The second pulls every address out of the log and counts how many lines each appears on: `sort` puts equal addresses next to each other, and `uniq -c` counts each run.

```bash on:srv1
grep -E 'Failed password for (root|admin) ' /srv/logs/auth.log
grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}' /srv/logs/auth.log | sort | uniq -c
```

```text
Dec 14 03:10:09 web1 sshd[2215]: Failed password for root from 203.0.113.9 port 50130 ssh2
      1 192.168.1.20
      4 198.51.100.200
      7 203.0.113.9
```

The first line matched `root`. The `admin` attempts say `for invalid user admin`, so `for` isn't followed by `admin` and they don't fit.

The second pattern describes an Internet Protocol (IP) version 4 address:

| Piece | Matches |
|---|---|
| `[0-9]{1,3}` | one to three digits |
| `\.` | a real dot |
| `( … ){3}` | the group of digits and dot, three times: `203.0.113.` |
| `[0-9]{1,3}` | the last one to three digits: `9` |

Each output line is a count, then an address. The scanner `203.0.113.9` appears on 7 lines, a second attacker `198.51.100.200` on 4, and `192.168.1.20`, the workstation `ws1`'s address, on 1 (a normal login).

```show
title: "-o prints only what [[:alnum:]]+ swallowed"
text: "Step through 'Invalid user [[:alnum:]]+' on the test1 line, then the same with [a-z]+."
simplifies: "Each -o output is cut to the test1 line's match; the other four matches are left for Task 2. grep takes the longest match at the leftmost place it can."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "shell-text-regex on srv1, GNU grep 3.11 (run Dec 21)"}
simulate:
  - caption: "The whole line, for reference. The name the attacker tried is test1, with a digit at the end."
    run:
      cmd: grep 'Invalid user test1' /srv/logs/auth.log
      out: "Dec 14 03:11:40 web1 sshd[2230]: Invalid user test1 from 198.51.100.200 port 41002"
      hl: {"test1": info}
  - caption: "The literal part, Invalid user and a space, matches first. Then [[:alnum:]]+ takes one letter or digit, and as many more as follow: t, e, s, t, 1. The space after test1 isn't a letter or digit, so it stops. -o prints only the matched text, not the line."
    run:
      cmd: "grep -oE 'Invalid user [[:alnum:]]+' /srv/logs/auth.log"
      out: "Invalid user test1"
      hl: {"Invalid user test1": ok}
  - caption: "Now with [a-z]+, small letters only. The class has no digits, so the repetition stops at the 1, and the output says test: a name nobody tried."
    run:
      cmd: "grep -oE 'Invalid user [a-z]+' /srv/logs/auth.log"
      out: "Invalid user test"
      hl: {"Invalid user test": bad}
  - caption: "The repetition always runs as far as its class allows, so the class you repeat decides where the match ends. Choose it to fit every character the field can hold."
```

**Predict.** Five lines say `Invalid user`. How many different names will be in your answer?

**Task 2.** List each user name the attackers tried that doesn't exist, once each, in `/root/answers/invalid-users`. The three lines:

1. show every match, `Invalid user` and the name;
2. keep only the name and save the list: `cut -d' ' -f3` splits each match at spaces and keeps the third word (lab `shell-text-filters` teaches `cut`), and `sort -u` sorts and keeps one of each;
3. show the file.

```bash on:srv1
grep -oE 'Invalid user [[:alnum:]]+' /srv/logs/auth.log
grep -oE 'Invalid user [[:alnum:]]+' /srv/logs/auth.log | cut -d' ' -f3 | sort -u > /root/answers/invalid-users
cat /root/answers/invalid-users
```

### What happened

```text
admin
oracle
pi
test1
```

Five matches, four names: `admin` was tried from two addresses, and `sort -u` kept one of each.

With `[a-z]+` the list would have said `test`. That looks plausible and is wrong, the most dangerous kind of mistake. Repetition in a regex is **greedy**: it takes as much as it can while the rest of the pattern still matches. So the class you repeat decides where the match ends.

POSIX states the rule for the whole match, not just for one repetition: of all the places a pattern could match, the earliest one wins, and there the match is "the longest of the leftmost matches" ([POSIX, Regular Expressions](https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap09.html)). That is why grep -o printed Invalid user test1 and not a shorter piece of it.

<details class="deeper"><summary>Going deeper: how grep runs a pattern, and when patterns get slow</summary>

There are two broad ways to run a regex. One tries each alternative in turn and backs up when it fails. The other, which Ken Thompson, the author of grep, described in 1968, follows all alternatives at once.

Russ Cox, in his history of regex engines, shows that the backtracking approach, used by Perl, PCRE (Perl Compatible Regular Expressions), Python and Ruby, can take exponential time on some patterns, so that his test case "will not scale much beyond" a size of 25, while Thompson's method takes time in proportion to the pattern's length times the text's length.

Cox notes that awk, GNU grep and GNU awk, among others, build deterministic finite automata (DFAs), a form of the all-at-once method ([Cox, 2007](https://swtch.com/~rsc/regexp/regexp1.html)).

One feature breaks that guarantee: the **back-reference**, written as a backslash and a digit, which matches the same text an earlier group matched. The GNU grep manual page warns that "Back-references are very slow, and may require exponential time" ([grep(1)](https://manpages.debian.org/trixie/grep/grep.1.en.html)). Cox explains that "no one knows how to implement regular expressions with backreferences efficiently": the problem is NP-complete (NP stands for nondeterministic polynomial time). This lab's patterns use no back-references, so that warning doesn't apply to them.

</details>

```quiz
question: "Why does grep -o 'user [a-z]+ from' print nothing?"
choices:
  - text: "Without -E it is a basic regular expression, where + is an ordinary character"
    correct: true
    why: "In BRE the pattern asks for a literal plus sign; write \\+ in GNU grep, or use -E."
  - text: "-o only works with -E"
    why: "-o works with both dialects; the second command, with \\+, printed matches."
  - text: "The log has no lowercase user names"
    why: "It does: the ERE version found admin and oracle."
```

<details class="deeper"><summary>Going deeper: where egrep and fgrep came from</summary>

**egrep and fgrep.** McIlroy recalls that grep "also inspired Al Aho" to write egrep, for the full syntax, and fgrep, for fixed strings, both in the Seventh Edition ([McIlroy, 1987](https://mcilroy.cs.dartmouth.edu/reader.pdf)). Cox calls Aho's egrep, from 1979, "the first Unix tool to provide the full regular expression syntax" ([Cox, 2007](https://swtch.com/~rsc/regexp/regexp1.html)).

</details>

## Part 3 — Searching a tree: -r, -l, -i, -w and -v

### The idea

Someone switched on debug output in one of the shop's configuration files. Debug output means the shop writes every request's details to disk. There are six files in three folders under `/srv/conf`, and the setting can be written in several ways. You want the list of *files*, not the lines, and only files where debug is really on.

### See it

Start wide. `-r` searches every file under `/srv/conf`, `-i` ignores case, and `-n` adds line numbers:

```bash on:srv1
grep -rin debug /srv/conf
```

```text
/srv/conf/site/mail.conf:2:# debug = true   (uncomment to trace mail)
/srv/conf/site/cache.conf:2:Debug=True
/srv/conf/site/search.conf:2:debug_level = on
/srv/conf/workers/images.conf:3:nodebug = true
/srv/conf/workers/queue.conf:2:   debug   =   yes
/srv/conf/app.conf:2:debug = false
```

Each output line has three parts, separated by colons: the file, the line number, then the line itself. `-r` walks the directories in the order they list their files, so your order may differ. `-i` caught `Debug` with a capital D.

One detail of -r matters on a real server. The manual page says it reads every file under each directory, "following symbolic links only if they are on the command line"; links met on the way down are not followed, while -R follows them all ([grep(1)](https://manpages.debian.org/trixie/grep/grep.1.en.html)). So a configuration directory that links to files elsewhere can hide a setting from grep -r. When a search under /etc comes back empty and you expected a hit, try -R.

Six candidates, and only two are live debug switches. The other four are:

- a comment (`#` at the start: the program reading the file ignores the line);
- a different setting (`debug_level`);
- a word that contains debug (`nodebug`);
- debug switched off (`false`).

Now describe the live one, in plain words: at the start of the line, maybe after spaces, the word `debug`, maybe spaces, `=`, maybe spaces, then a value that means on. Then turn each part into a regex piece:

| Need | Regex piece |
|---|---|
| start of the line, maybe indented | `^[[:space:]]*` |
| the setting's name, any case | `debug` with `-i` |
| `=` with or without spaces | `[[:space:]]*=[[:space:]]*` |
| a value meaning on | `true`, `yes` or `on`, as a group of alternatives |

```show
title: "Each candidate line, and why it is or isn't debug on"
text: "Step through the six lines grep -rin debug found, against the full pattern."
simplifies: "One line per file, as grep -rin printed them; the mail.conf comment is cut short."
scene:
  type: table
  from: "shell-text-regex, GNU grep 3.11 on pyite/linux (grep -rin debug /srv/conf, README)"
tables:
  "candidates under /srv/conf":
    columns: [file, line, "matches the full pattern?"]
    rows:
      - [site/mail.conf, "# debug = true (uncomment…)", ""]
      - [site/cache.conf, "Debug=True", ""]
      - [site/search.conf, "debug_level = on", ""]
      - [workers/images.conf, "nodebug = true", ""]
      - [workers/queue.conf, "   debug   =   yes", ""]
      - [app.conf, "debug = false", ""]
simulate:
  - caption: "grep -rin debug found six candidate lines. -i caught Debug with a capital D."
  - caption: "^[[:space:]]* allows only spaces before debug, so the # comment fails. nodebug fails too: the pattern is tied to the line's start (anchored by ^), and no comes before debug."
    tables: {"candidates under /srv/conf": {set: [[site/mail.conf, "# debug = true (uncomment…)", "no: comment"], [workers/images.conf, "nodebug = true", "no: text before debug"]]}}
  - caption: "After debug the pattern wants spaces or =, so debug_level fails. After the = it wants true, yes or on, so false fails."
    tables: {"candidates under /srv/conf": {set: [[site/search.conf, "debug_level = on", "no: other name"], [app.conf, "debug = false", "no: off"]]}}
  - caption: "cache.conf and queue.conf match: -i ignores case, and spaces are allowed around everything. With -l, grep prints only these two file names."
    tables: {"candidates under /srv/conf": {set: [[site/cache.conf, "Debug=True", "yes"], [workers/queue.conf, "   debug   =   yes", "yes"]]}}
    mark: {"candidates under /srv/conf": {site/cache.conf: ok, workers/queue.conf: ok}}
```

**Predict.** Would `grep -rliw debug /srv/conf` give the right list? Which of the wrong candidates does `-w` remove, and which does it keep?

**Task 3.** Write the list of files under `/srv/conf` that really switch debug on into `/root/answers/debug-on`. The first line tries the shortcut from the Predict: `-r`, `-l` (file names only), `-i` and `-w` (whole words only). The second runs the full pattern with `-E` and saves the file names. The third shows them.

```bash on:srv1
grep -rliw debug /srv/conf
grep -rliE '^[[:space:]]*debug[[:space:]]*=[[:space:]]*(true|yes|on)' /srv/conf > /root/answers/debug-on
cat /root/answers/debug-on
```

### What happened

`-w` removed `debug_level` and `nodebug`. A whole word ends where a letter, digit or underscore stops, so `debug` inside `debug_level` or `nodebug` isn't a whole word.

The manual page defines -w as selecting "only those lines containing matches that form whole words", where the match must sit at the edge of the line or next to a character that is not a letter, digit or underscore ([grep(1)](https://manpages.debian.org/trixie/grep/grep.1.en.html)). It is a shortcut for one kind of boundary, not a description of a setting.

That is why it could not tell a comment from a live line: the word debug in the comment is still a whole word. So `-w` kept the comment in `mail.conf` and the switched-off `app.conf`: four files, two of them wrong. The full pattern gave the two right ones, `/srv/conf/site/cache.conf` and `/srv/conf/workers/queue.conf`.

`-v` is the other half of reading configuration: it prints the lines that do *not* match. The pattern `^[[:space:]]*(#|$)` means "maybe spaces, then either `#` or the end of the line", that is, a comment or a blank line. So `grep -vE '^[[:space:]]*(#|$)' FILE` prints a file without its comments and blank lines, and you see only the settings in force. Here it is on the shop's main configuration file, first four lines:

```bash on:srv1
grep -vE '^[[:space:]]*(#|$)' /etc/shop/shop.conf | head -n 4
```

```text
[server]
listen_port = 8080
workers = 2
log_file = /var/log/shop/shop.log
```

```quiz
question: "grep -rl debug /srv/conf also lists mail.conf. What does that tell you about mail.conf?"
choices:
  - text: "Only that the text debug appears somewhere in it"
    correct: true
    why: "A plain pattern matches anywhere, comments included; here it is in a comment."
  - text: "That debug is switched on in it"
    why: "The line is # debug = true, a comment, so the program reading the file ignores it."
  - text: "That grep found the setting at the start of a line"
    why: "Nothing anchors the pattern; that needs ^."
```

## Summary

- A regular expression describes text, and grep prints every line where the pattern matches somewhere. Put the pattern in single quotes so that the shell leaves it alone.
- A plain search for a number finds it in paths and byte counts too. You counted the real 404s by describing where the status sits: after the closing quote and a space.
- Anchors tie a pattern to the start or end of a line. A dot matches any character, so a real dot needs a backslash.
- Basic and extended regular expressions describe the same things. They differ in which characters are special without a backslash, and the extended form is easier once you need repetition or groups.
- Repetition takes as much as its class allows, so the class decides where the match ends. You pulled out each user name whole by allowing digits as well as letters.
- Named classes follow the locale. A range such as a to z has a defined meaning only in the POSIX locale.
- You searched a tree of configuration files and listed only those that switch debug on. A whole-word search still found a comment and a setting that was off, and the full pattern did not.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Regular expression (regex) | A small language for describing text | A pattern that describes text |
| Glob | A file-name pattern that the shell expands before the command runs | A regex is not a glob |
| Bracket expression | A list in square brackets that stands for exactly one character | The pieces |
| Anchor | A piece that matches a place, the start or end of the line, and no character | The pieces |
| Named class | A named set of characters, such as letters and digits, that follows the locale | The pieces |
| Locale | The system's language settings | The pieces |
| Alternation | A vertical bar between patterns: one or the other | The pieces, Part 2 |
| Basic and extended (BRE, ERE) | The two dialects POSIX defines; plain grep uses the first and grep -E the second | Two dialects: basic and extended |
| Group | Pieces in parentheses, treated as one by what follows | The pieces |
| Greedy | Taking as much text as possible while the rest of the pattern still matches | Part 2 |
| Back-reference | A piece that matches the same text an earlier group matched | Part 2 |
| Whole word | Text bounded by the line's edge or by a character that is not a letter, digit or underscore | Part 3 |

## Verify

```console
labctl check shell-text-regex
```

The **Checks** panel runs the same checks.

## Security lens

- The scanner's 404s for `/.env` and `/.git/config` show what attackers hope a server exposes: secrets and source code. `grep -E '" 404 ' access.log | cut -d' ' -f1 | sort | uniq -c` names who is looking (run it in `/srv/logs`, or give the full path).
- An attacker who can edit a log can also hide in it. A log you only read on the server it came from is evidence an intruder may have touched; ship logs elsewhere as they are written (the linux-logs module covers this).
- An unanchored pattern in an alert or a firewall rule fires on the wrong lines, or misses the right ones. The plain `404` search above is exactly how alerts get ignored.
- A pattern can be an attack surface. When a program lets outside users supply a regex, or runs a careless pattern on text attackers control, a backtracking engine can be made to take exponential time; GNU grep's own manual page warns the same of back-references. Prefer simple patterns without back-references on untrusted input.
- Debug switches write secrets (requests, sessions, passwords) to disk. Notice it: `grep -rliE '^[[:space:]]*debug[[:space:]]*=[[:space:]]*(true|yes|on)' /etc /srv` after every change.

## Further consideration

1. The address pattern `([0-9]{1,3}\.){3}[0-9]{1,3}` also matches `999.999.999.999`. When is "good enough" fine for a regex, and when must it be exact?
2. A log line may contain anything a client sends, including text that looks like another log line. What could an attacker achieve by sending a request whose path contains `" 200 `?

## Reference

- [GNU grep manual, Regular Expressions](https://www.gnu.org/software/grep/manual/html_node/Regular-Expressions.html): the pieces, character classes, anchors, repetition, alternation, and "Basic vs Extended" (Concepts, Parts 1 and 2)
- [GNU grep manual, Command-line Options](https://www.gnu.org/software/grep/manual/html_node/Command_002dline-Options.html): `-c`, `-o`, `-v`, `-i`, `-w` (word constituents are letters, digits and the underscore), `-n`, `-r`, `-l`, `-E`, `-F` (Concepts, Part 3)
- [regex(7)](https://man7.org/linux/man-pages/man7/regex.7.html) and [POSIX, Regular Expressions](https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap09.html): basic and extended regular expressions, bracket expressions and named classes, leftmost-longest matching; the twelve classes defined in every locale, ranges left unspecified outside the POSIX locale, and the implementation-defined escaped question mark, plus and bar in BRE (Concepts, Part 2)
- [Apache HTTP Server, Log Files](https://httpd.apache.org/docs/2.4/logs.html): the combined log format, field by field (Part 1)
- [RFC 9110 §15](https://www.rfc-editor.org/rfc/rfc9110.html#section-15): status code classes 4xx and 5xx, 404 Not Found (Part 1)
- [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737.html): the IPv4 address blocks reserved for documentation (What's real here)
- [Wikipedia, Regular expression](https://en.wikipedia.org/wiki/Regular_expression): Kleene's 1951 description of regular languages and Thompson's use of the notation in QED, each cited there (Introduction)
- Russ Cox, "Regular Expression Matching Can Be Simple And Fast", swtch.com, January 2007, [web page](https://swtch.com/~rsc/regexp/regexp1.html): Thompson's 1968 paper, ed in the First Edition and grep in the Fourth, Aho's egrep in 1979, backtracking against Thompson's method, DFAs in GNU grep and awk, back-references being NP-complete (Part 2, Security lens, Introduction, Part 2 Going deeper)
- M. D. McIlroy, "A Research UNIX Reader: Annotated Excerpts from the Programmer's Manual, 1971-1986", AT&T Bell Laboratories Computing Science Technical Report 139, 1987, [PDF](https://mcilroy.cs.dartmouth.edu/reader.pdf): Aho's egrep and fgrep in the Seventh Edition (Concepts, Part 2 Going deeper)
- [POSIX, grep](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/grep.html): the rationale for merging the three greps into one (Concepts)
- [grep(1), Debian trixie](https://manpages.debian.org/trixie/grep/grep.1.en.html): egrep and fgrep deprecated, ranges and locales, -w, -r and -R with symbolic links, exit statuses, back-references and their cost (Concepts, Parts 2 and 3, Security lens)
