# Regular expressions with grep

## Before you start

- `shell-first-steps-files-and-pipes`: `grep`, `-i`, `-v`, `-c`, `-n`, `sort`, `uniq`.
- `shell-text-streams`: redirection into a file, pipes.

## Scenario

The shop's web server, `web1`, was probed overnight, and its logs were copied to `srv1` under `/srv/logs` for you to read. Last lab you steered output into files; now you find the lines that matter in them.

A plain word search finds too much or too little. So in this lab you describe the lines you want precisely, with regular expressions. At the end you search a whole tree of configuration files for a setting someone left on.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

Open a terminal on `srv1`; you are `root`.

> **What's real here.** `grep` and every command in this lab are the real programs a Debian server runs, so what you learn works on any Linux server. The text they read is staged. There is no `web1` in this lab: when the lab started, it wrote two short logs into `/srv/logs` (25 web requests and a few lines of a Secure Shell (SSH) log), in the same formats a real web server and SSH server write. The addresses in them come from ranges that Request for Comments (RFC) 5737, an internet standard, sets aside for documentation, so they belong to nobody. The six small files under `/srv/conf` and the shop's `/etc/shop/shop.conf` are configuration files no program reads here: changing them switches nothing on or off. A real server's logs are the same shape, only far longer, which is exactly when a precise pattern pays off.

## Concepts for this lab

### A pattern that describes text

`grep WORD` from lab `shell-first-steps-files-and-pipes` finds lines containing `WORD` anywhere. That is often not what you mean. "Status 404" is not the same as "the characters 404 somewhere on the line".

A **regular expression** (regex) is a small language for describing text. Think of telling a friend what to look for in a phone book: not "Smith", but "a name that starts with Mc". A regex can say "a quote, a space, three digits, a space", or "a line that starts with `debug`".

`grep` reads a file line by line. For each line, it tries the regex at every position, and prints the line if the regex **matches** (fits) somewhere in it.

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

### Two dialects: basic and extended

POSIX defines two flavours of regex, and `grep` speaks both (GNU grep manual, "Basic vs Extended"). They describe the same things; the difference is which characters are special without a backslash.

| | Basic regular expressions (BRE) | Extended regular expressions (ERE) |
|---|---|---|
| How | `grep 'PATTERN'` | `grep -E 'PATTERN'` |
| `+ ? { } ( )` and the bar | ordinary characters; GNU grep gives them their special meaning when you put a backslash before each: `\+`, `\(` | special as written |
| Example | `grep 'user [a-z]\+ from'` | `grep -E 'user [a-z]+ from'` |

ERE needs fewer backslashes, so use `-E` whenever you need repetition or groups. `-F` is the opposite: no special characters at all, every character literal.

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
text: "Step through '\" 404 ' against three lines of the access log."
simplifies: "Three lines are drawn; grep's real matcher compiles the pattern into an automaton and skips ahead instead of trying each position in turn, with the same result."
stage:
  nodes:
    grep: {at: [60, 130], icon: "🔎", label: "grep '\" 404 '"}
    l3: {at: [320, 30], icon: "📄", label: "line 3 (logo.png)"}
    l4: {at: [320, 130], icon: "📄", label: "line 4 (404-sale)"}
    l7: {at: [320, 230], icon: "📄", label: "line 7 (wp-login)"}
  links:
    - grep-l3
    - grep-l4
    - grep-l7
tables:
  "lines tried":
    columns: [line, "where 404 appears", "\" 404 matches?"]
    rows: []
simulate:
  - caption: "Line 3 contains 404 only inside the byte count 14045. Nowhere is it preceded by a quote and a space, so the pattern fails at every position."
    send: [{from: grep, to: l3, label: "try", color: "#1c7ed6"}]
    tables: {"lines tried": {set: [["3", "in 14045", "no"]]}}
    ports: {grep:l3: {text: "no", tone: muted}}
  - caption: "Line 4's path /promo/404-sale has 404 after a slash, not after a quote and space. Its real status is 200. No match."
    send: [{from: grep, to: l4, label: "try", color: "#1c7ed6"}]
    tables: {"lines tried": {set: [["4", "in the path", "no"]]}}
    ports: {grep:l4: {text: "no", tone: muted}}
  - caption: "Line 7 has HTTP/1.1\" 404 512: a quote, a space, 404, a space. The pattern matches, so grep counts the line."
    send: [{from: grep, to: l7, label: "try", color: "#1c7ed6"}]
    tables: {"lines tried": {set: [["7", "the status field", "yes"]]}}
    ports: {grep:l7: {text: "match", tone: ok}}
  - caption: "grep does the same for every line of the log. Only a status field has a quote and a space right before its 404, so the count is now the number of 404 answers, not the number of lines that happen to contain 404."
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
simplifies: "One line is followed character by character in words; grep matches the longest text it can at the leftmost position, which is what the steps show."
stage:
  nodes:
    line: {at: [60, 130], icon: "📄", label: "Invalid user test1 from…"}
    grep: {at: [300, 130], icon: "🔎", label: "grep -oE"}
    out: {at: [540, 130], icon: "🖥", label: "output"}
  links:
    - line-grep
    - grep-out
tables:
  "matching":
    columns: [pattern part, text it takes]
    rows: []
simulate:
  - caption: "The literal part, Invalid user and a space, matches at the leftmost place it can, after sshd[2230]: ."
    send: [{from: line, to: grep, label: "line", color: "#1c7ed6"}]
    tables: {"matching": {set: [["Invalid user ", "Invalid user "]]}}
  - caption: "[[:alnum:]]+ takes one letter or digit, then as many more as follow: t, e, s, t, 1. The space after test1 is not alphanumeric, so it stops."
    tables: {"matching": {set: [["[[:alnum:]]+", "test1"]]}}
  - caption: "-o prints only the matched text, not the line."
    send: [{from: grep, to: out, label: "Invalid user test1", color: "#2b8a3e"}]
  - caption: "Now the same line with [a-z]+ in place of [[:alnum:]]+. The class has no digits, so the repetition stops at the 1, and the output says test: a name nobody tried."
    tables: {"matching": {set: [["[a-z]+ (instead)", "test"]]}}
    send: [{from: grep, to: out, label: "Invalid user test", color: "#c92a2a"}]
  - caption: "The repetition always runs as far as its class allows. So the class you repeat decides where the match ends: choose it to fit every character the field can hold."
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
text: "Step through grep -rliE '^[[:space:]]*debug[[:space:]]*=[[:space:]]*(true|yes|on)' over the six files."
simplifies: "Only the debug lines of each file are shown; grep -l stops reading a file at its first match."
stage:
  nodes:
    conf: {at: [60, 130], icon: "📁", label: "/srv/conf"}
    site: {at: [280, 40], icon: "📁", label: "site"}
    workers: {at: [280, 130], icon: "📁", label: "workers"}
    app: {at: [280, 220], icon: "📄", label: "app.conf"}
  links:
    - conf-site
    - conf-workers
    - conf-app
tables:
  "candidates":
    columns: [file, line, "match?"]
    rows: []
simulate:
  - caption: "In site, mail.conf's line starts with #: ^[[:space:]]* allows only spaces before debug, so a comment fails."
    send: [{from: conf, to: site, label: "-r", color: "#1c7ed6"}]
    tables: {"candidates": {set: [["site/mail.conf", "# debug = true", "no: comment"]]}}
  - caption: "cache.conf's Debug=True matches with -i, which ignores case in the pattern and the line. search.conf's debug_level fails: after debug comes _, not spaces or =."
    tables: {"candidates": {set: [["site/cache.conf", "Debug=True", "yes"], ["site/search.conf", "debug_level = on", "no: other name"]]}}
    ports: {conf:site: {text: "1 file", tone: ok}}
  - caption: "In workers, nodebug fails the anchor, because no comes before debug. queue.conf's indented line matches: spaces are allowed around everything."
    send: [{from: conf, to: workers, label: "-r", color: "#1c7ed6"}]
    tables: {"candidates": {set: [["workers/images.conf", "nodebug = true", "no: anchor"], ["workers/queue.conf", "   debug   =   yes", "yes"]]}}
    ports: {conf:workers: {text: "1 file", tone: ok}}
  - caption: "app.conf has debug = false, which isn't in (true|yes|on). Two files are printed, by -l, as names only."
    send: [{from: conf, to: app, label: "-r", color: "#1c7ed6"}]
    tables: {"candidates": {set: [["app.conf", "debug = false", "no: off"]]}}
    ports: {conf:app: {text: "no", tone: muted}}
```

**Predict.** Would `grep -rliw debug /srv/conf` give the right list? Which of the wrong candidates does `-w` remove, and which does it keep?

**Task 3.** Write the list of files under `/srv/conf` that really switch debug on into `/root/answers/debug-on`. The first line tries the shortcut from the Predict: `-r`, `-l` (file names only), `-i` and `-w` (whole words only). The second runs the full pattern with `-E` and saves the file names. The third shows them.

```bash on:srv1
grep -rliw debug /srv/conf
grep -rliE '^[[:space:]]*debug[[:space:]]*=[[:space:]]*(true|yes|on)' /srv/conf > /root/answers/debug-on
cat /root/answers/debug-on
```

### What happened

`-w` removed `debug_level` and `nodebug`. A whole word ends where a letter, digit or underscore stops, so `debug` inside `debug_level` or `nodebug` isn't a whole word. But `-w` kept the comment in `mail.conf` and the switched-off `app.conf`: four files, two of them wrong. The full pattern gave the two right ones, `/srv/conf/site/cache.conf` and `/srv/conf/workers/queue.conf`.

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

## Verify

```console
labctl check shell-text-regex
```

The **Checks** panel runs the same checks.

## Security lens

- The scanner's 404s for `/.env` and `/.git/config` show what attackers hope a server exposes: secrets and source code. `grep -E '" 404 ' access.log | cut -d' ' -f1 | sort | uniq -c` names who is looking (run it in `/srv/logs`, or give the full path).
- An attacker who can edit a log can also hide in it. A log you only read on the server it came from is evidence an intruder may have touched; ship logs elsewhere as they are written (module 31).
- An unanchored pattern in an alert or a firewall rule fires on the wrong lines, or misses the right ones. The plain `404` search above is exactly how alerts get ignored.
- Debug switches write secrets (requests, sessions, passwords) to disk. Notice it: `grep -rliE '^[[:space:]]*debug[[:space:]]*=[[:space:]]*(true|yes|on)' /etc /srv` after every change.

## Further consideration

1. The address pattern `([0-9]{1,3}\.){3}[0-9]{1,3}` also matches `999.999.999.999`. When is "good enough" fine for a regex, and when must it be exact?
2. A log line may contain anything a client sends, including text that looks like another log line. What could an attacker achieve by sending a request whose path contains `" 200 `?

## Reference

- [GNU grep manual, Regular Expressions](https://www.gnu.org/software/grep/manual/html_node/Regular-Expressions.html): the pieces, character classes, anchors, repetition, alternation, and "Basic vs Extended" (Concepts, Parts 1 and 2)
- [GNU grep manual, Command-line Options](https://www.gnu.org/software/grep/manual/html_node/Command_002dline-Options.html): `-c`, `-o`, `-v`, `-i`, `-w` (word constituents are letters, digits and the underscore), `-n`, `-r`, `-l`, `-E`, `-F` (Concepts, Part 3)
- [regex(7)](https://man7.org/linux/man-pages/man7/regex.7.html) and [POSIX, Regular Expressions](https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap09.html): basic and extended regular expressions, bracket expressions and named classes, leftmost-longest matching (Concepts, Part 2)
- [Apache HTTP Server, Log Files](https://httpd.apache.org/docs/2.4/logs.html): the combined log format, field by field (Part 1)
- [RFC 9110 §15](https://www.rfc-editor.org/rfc/rfc9110#section-15): status code classes 4xx and 5xx, 404 Not Found (Part 1)
- [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737): the IPv4 address blocks reserved for documentation (What's real here)
