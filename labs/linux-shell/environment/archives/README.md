# Archives with tar, and four compressors

## Before you start

- `shell-files-tree`: reading `ls -l` field by field, owners and modes (permissions), and `chmod`.
- `shell-environment-docs`: opening `man tar` and reading its SYNOPSIS (the summary of how to call it).

## Scenario

`alice` keeps the office web site in the folder `/srv/site`. A backup of it from 1 December sits in `/srv/backup`. Since then, two things changed: alice edited the home page on purpose, and someone broke the script `deploy.sh`.

In this lab you will:

1. take a fresh backup before touching anything;
2. find out what changed since 1 December;
3. put back just the broken file, with its owner and permissions;
4. measure four compressors on the web server's log.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

Open a terminal on `srv1`; you are `root`, the administrator account. Every output below was captured on this lab's `srv1`, with GNU tar 1.35. GNU ("GNU's Not Unix") is the free-software project that writes `tar`, `gzip` and most of the everyday commands.

> **What's real here.** `tar`, `gzip`, `bzip2`, `xz` and `zstd` are the real Debian programs, and they behave here exactly as on any Linux server. The story around them is staged. The lab builds the site, the "1 December" backup and the log each time it starts. It sets the files' modification times back to 1 December 18:00 before making the backup, so the backup looks a week old. That is why the backup file itself, and the folders, carry the date and time your lab started (Dec 15 16:21 in the outputs below; yours will differ). The access log is made up by a script, the same bytes on every start, so your compressed sizes match the ones below. No web server runs, and `deploy.sh` is never run.

## Concepts for this lab

### Bundling and squeezing are two jobs

People say "zip it up" for two separate jobs. Think of moving house: first you pack many things into one box, then you might vacuum-seal the box to make it smaller.

- An **archive** is the box. It bundles many files and folders into one file. For each one it keeps the name, owner, group, permissions and modification time. `tar` does this job (the name comes from "tape archive", from when backups went to tape). A `.tar` file is about as big as the files inside it: nothing is squeezed yet.
- A **compressor** is the vacuum seal. It makes one stream of bytes smaller by finding repetition in it, and later makes it whole again, byte for byte. `gzip`, `bzip2`, `xz` and `zstd` are compressors. Each works on one file at a time.

The Unix habit is to combine them: `tar` writes the bundle, and a compressor squeezes it. So `site.tar.gz` is a tar archive compressed with gzip. Keeping the two jobs apart means any compressor works with any archive. One letter tells `tar` to run the compressor for you.

### What tar records

Each file or folder inside an archive is called a **member**. For every member, the archive holds a **header** and then the member's content. The header is a small record of facts about the member: its name, its mode (permissions), its owner and group (as numbers and as names), its size and its modification time. A folder has a header and no content.

`tar -tv` prints those headers, one line per member, laid out like `ls -l`.

When you unpack (extract) as root, GNU tar gives each file the owner and permissions from its header; the manual page tar(1) calls this the "default for superuser". An ordinary user can't give files away to someone else, so when one extracts the same archive, every file comes out owned by that user.

### How tar options are written

`tar` takes one-letter options, and you may bundle several behind one dash: `tar -czvf FILE` means `-c -z -v -f FILE`. Put `f` last in the bundle, because the word right after it is the archive's file name. The letters this lab uses:

| Option | Means |
|---|---|
| `-c`, `-t`, `-x`, `-d` | create, list (table), extract, compare (diff) with the files on disk |
| `-f FILE` | the archive file; without it, tar uses the `TAPE` variable or a built-in default |
| `-v` | verbose: print each name, or with `-t` a long listing |
| `-z`, `-j`, `-J`, `--zstd` | compress or decompress with gzip, bzip2, xz, zstd |
| `-C DIR` | change into `DIR` first |
| `-O` | extract to standard output (the screen) instead of to a file |

Exactly one of `-c`, `-t`, `-x` or `-d` says what tar should do; the other letters change how.

### Exit status

Every command ends with a number called its **exit status**: `0` means success, anything else means something else happened. bash keeps the last one in `$?`, so `echo $?` prints it (lab `shell-first-steps-commands` showed this). In Part 2 you'll see what `1` means to `tar -d`.

## Part 1 — A backup before you touch anything

### The idea

Before you restore anything, back up what is there now, so you can go back if the restore goes wrong or the "broken" file held something someone needed. And look at the old backup before you trust it.

### See it

First look at both folders, then list what is inside the old backup without unpacking it:

```bash on:srv1
ls -l /srv/site /srv/backup
tar -tvf /srv/backup/site-2026-12-01.tar.gz
```

- `ls -l` with two folders lists each one under its own heading, in alphabetical order.
- `tar -tvf FILE`: `-t` lists the members, `-v` makes it a long listing, `-f` names the archive. You don't need `-z` to read a `.gz` archive: GNU tar notices the compression by itself when it reads.

```text
/srv/backup:
total 4
-rw-r--r-- 1 root root 476 Dec 15 16:21 site-2026-12-01.tar.gz

/srv/site:
total 20
-rw-r--r-- 1 alice alice    5 Dec 15 16:21 deploy.sh
drwxr-xr-x 2 alice alice 4096 Dec 15 16:21 img
-rw-r--r-- 1 alice alice   45 Dec 15 16:21 index.html
-rw------- 1 alice alice   33 Dec  1 18:00 secrets.conf
-rw-r--r-- 1 alice alice   34 Dec  1 18:00 style.css
drwxr-xr-x alice/alice       0 2026-12-15 16:21 site/
-rw-r--r-- alice/alice      45 2026-12-01 18:00 site/index.html
drwxr-xr-x alice/alice       0 2026-12-15 16:21 site/img/
-rw-r--r-- alice/alice       8 2026-12-01 18:00 site/img/logo.png
-rw-r--r-- alice/alice      34 2026-12-01 18:00 site/style.css
-rwxr-x--- alice/alice     106 2026-12-01 18:00 site/deploy.sh
-rw------- alice/alice      33 2026-12-01 18:00 site/secrets.conf
```

The first part is `ls -l`. The backup file is readable by everyone (`rw-r--r--`). In `/srv/site`, `deploy.sh` and `index.html` were changed at the lab's start time, while `secrets.conf` and `style.css` still carry 1 December.

The last seven lines are tar's listing of the backup. Each line is one member's header, read left to right:

| Field | Example | Means |
|---|---|---|
| mode | `-rwxr-x---` | type and permissions, as in `ls -l` |
| owner/group | `alice/alice` | who owns it, and its group |
| size | `106` | bytes of content (`0` for a folder) |
| time | `2026-12-01 18:00` | modification time |
| name | `site/deploy.sh` | where it will land when extracted |

Compare `deploy.sh` in the two lists. In the backup it is 106 bytes and executable (`rwxr-x---`); on disk it is 5 bytes and not executable.

Now look at the names. They start with `site/`, not `/srv/site/`. That matters on extract, because tar puts each member at its name, under the folder you are in. If you give tar an absolute path (one starting with `/`), GNU tar removes the leading `/` and tells you so. Try it with a throwaway archive in `/tmp`:

```bash on:srv1
tar -czf /tmp/abs.tar.gz /srv/site
tar -tzf /tmp/abs.tar.gz | head -3
```

- `tar -czf /tmp/abs.tar.gz /srv/site`: create (`-c`) a gzip-compressed (`-z`) archive in the file (`-f`) `/tmp/abs.tar.gz`, holding the folder `/srv/site`.
- `tar -tzf ... | head -3`: list its member names (no `-v`, so names only), and keep only the first three lines.

```text
tar: Removing leading `/' from member names
srv/site/
srv/site/index.html
srv/site/img/
```

The first line is tar's notice; the next three are member names, now `srv/site/...` with no leading `/`. tar does this so that extracting an archive can never write over a system file such as `/etc/passwd` by accident.

To get short names like the old backup's, use `-C /srv`: tar changes into `/srv` first and archives `site` from there.

**Predict.** Before you step through the card: the old backup holds `secrets.conf` with mode `rw-------`, readable only by its owner. Who on `srv1` can read that file's content from inside the archive?

```show
title: "tar -c writes headers and content into one stream"
text: "Step through the old backup's stream, member by member, in the order tar -tvf read it back: a header, then the content, then the next header."
simplifies: "The members are site-2026-12-01.tar.gz's, as tar -tvf listed them; tar also pads each member to 512-byte blocks and ends the archive with two empty blocks."
scene:
  type: lanes
  from: "shell-environment-archives, tar -tvf and ls -l /srv/backup on srv1 (README, Part 1)"
  lanes: [{hdr: "header"}, {body: "content (bytes)"}]
  slots: [{site: site/}, {index: index.html}, {img: img/}, {logo: img/logo.png}, {style: style.css}, {deploy: deploy.sh}, {secrets: secrets.conf}]
simulate:
  - caption: "tar starts with the folder site itself. Its header holds the name, the mode drwxr-xr-x and the owner alice/alice. A folder has no content of its own: size 0."
    pins: {now: site}
    mark: {hdr.site: {text: "drwxr-xr-x alice", tone: info}, body.site: {text: "none: a folder", tone: muted}}
  - caption: "Then each member in turn: a header, then that many bytes of content. index.html is 45 bytes, the folder img/ none, logo.png 8."
    pins: {now: logo}
    mark: {hdr.index: {text: "rw-r--r-- · 45", tone: info}, body.index: {text: "45 bytes", tone: info}, hdr.img: {text: "drwxr-xr-x", tone: info}, body.img: {text: "none: a folder", tone: muted}, hdr.logo: {text: "rw-r--r-- · 8", tone: info}, body.logo: {text: "8 bytes", tone: info}}
  - caption: "style.css, 34 bytes, comes next. Then deploy.sh, whose header says 106 bytes and rwxr-x---: the good, executable copy. On disk today it is 5 bytes and not executable."
    pins: {now: deploy}
    mark: {hdr.style: {text: "rw-r--r-- · 34", tone: info}, body.style: {text: "34 bytes", tone: info}, hdr.deploy: {text: "rwxr-x--- · 106", tone: ok}, body.deploy: {text: "106 bytes", tone: ok}}
  - caption: "secrets.conf's header keeps its mode, rw-------: only alice may read it, once it is extracted. Its 33 bytes follow in the stream like any other content."
    pins: {now: secrets}
    mark: {hdr.secrets: {text: "rw------- · 33", tone: warn}, body.secrets: {text: "33 bytes", tone: warn}}
  - caption: "-z sends the whole stream through gzip into one file of 476 bytes. That file is rw-r--r--, readable by everyone, so anyone on srv1 can read secrets.conf's content out of it."
    pins: {now: null}
    mark: {body.secrets: {text: "readable by all", tone: bad}}
```

**Task 1.** Back up the site as it is now into `/srv/backup/site-now.tar.gz`, with names starting `site/`, and make the archive readable only by root:

```bash on:srv1
tar -C /srv -czvf /srv/backup/site-now.tar.gz site
chmod 600 /srv/backup/site-now.tar.gz
ls -l /srv/backup
file /srv/backup/site-now.tar.gz
```

Line by line:

- `tar -C /srv -czvf /srv/backup/site-now.tar.gz site`: change into `/srv` (`-C`), create (`-c`) a gzip-compressed (`-z`) archive, print each name as it goes in (`-v`), write it to the file (`-f`) `/srv/backup/site-now.tar.gz`. The last word, `site`, is what to put in, a path relative to `/srv`.
- `chmod 600 FILE`: set the mode to `rw-------`, so only the owner, root, can read or write it.
- `ls -l /srv/backup`: check the new file's mode and size next to the old backup.
- `file FILE`: report what kind of data a file holds, from its content rather than its name.

### What happened

`-v` printed each member's name as it went in (those lines are left out here). Then `ls -l` and `file` printed:

```text
-rw-r--r-- 1 root root 476 Dec 15 16:21 site-2026-12-01.tar.gz
-rw------- 1 root root 401 Dec 15 16:32 site-now.tar.gz
/srv/backup/site-now.tar.gz: gzip compressed data, from Unix, original size modulo 2^32 10240
```

The new backup is `rw-------`: only root can read it. The old one is still `rw-r--r--`.

`file` says it is gzip data, and that the data before compression was 10240 bytes, for only 125 bytes of files. The rest is tar's bookkeeping, which gzip squeezes down to 401 bytes.

<details class="deeper"><summary>Going deeper: where 10240 bytes come from</summary>

`file` reads the gzip header and trailer: "gzip compressed data", the operating-system field ("from Unix"), and the size before compression. gzip stores that size in four bytes, so it counts modulo 2^32 (it would wrap around above 4 GiB).

The files add up to 125 bytes (5 + 45 + 33 + 34 + 8). Each of the seven members takes a 512-byte header, and each file's content is rounded up to whole 512-byte blocks. Then tar fills the archive out to a full record of twenty blocks: 20 × 512 = 10240.

</details>

The answer to the prediction is "everyone". The old backup is `rw-r--r--`, so any user can read the archive file, and anyone who can read it can list and extract it. The `rw-------` inside only applies to the file tar writes when it extracts. When `bob` extracted the old backup in a test on this server, every file, `secrets.conf` included, came out owned by `bob`. So a backup needs the protection of its most secret member, which is why you ran `chmod 600`.

```quiz
question: "You run tar -czf /root/etc.tar.gz /etc and later extract it in /tmp. Where does passwd end up?"
choices:
  - text: "/tmp/etc/passwd, because GNU tar stored the name as etc/passwd"
    correct: true
    why: "GNU tar strips the leading / on create, so members land under the current directory."
  - text: "/etc/passwd, overwriting the live file"
    why: "That would need absolute names; GNU tar removes the / unless you pass -P."
  - text: "/tmp/passwd"
    why: "tar keeps the directory part of each name, etc/ here."
```

## Part 2 — Compare, then restore one file

### The idea

An archive can tell you what has changed since it was made. `tar -d` reads each member and compares it with the file of the same name on disk. Then, to restore, you extract just the member you need by naming it after the archive. Every other file is left alone.

**Predict.** Which files will `tar -d` report? `index.html` has the same size as in the backup (45 bytes). How could `tar -d` still notice that it changed?

### See it

Member names start with `site/`, and tar compares each name with the path of the same name under the current folder. So run the comparison from `/srv`, where `site/index.html` means `/srv/site/index.html`:

```bash on:srv1
cd /srv
tar -dzf backup/site-2026-12-01.tar.gz
echo $?
```

- `cd /srv`: move into `/srv`. The archive's path, `backup/site-2026-12-01.tar.gz`, is now relative to it.
- `tar -dzf ARCHIVE`: compare (`-d`) a gzip-compressed (`-z`) archive file (`-f`) with the disk. It prints one line per difference; the output is read in "What happened" below.
- `echo $?`: print tar's exit status.

Before you restore, look at what you would get. `tar -xzOf ARCHIVE MEMBER` extracts (`-x`) just the named member, but `-O` sends its content to the screen instead of writing a file. It changes nothing on disk, so it's the safe way to look first:

```bash on:srv1
tar -xzOf backup/site-2026-12-01.tar.gz site/index.html
cat site/index.html
```

```text
<h1>Office</h1>
<p>Opening hours: 9 to 5</p>
<h1>Office</h1>
<p>Opening hours: 8 to 6</p>
```

The first two lines come from the backup, the last two from the file on disk. Both are 45 bytes, yet the opening hours differ: `ls -l` alone would not have shown it.

The card shows what Task 3's restore does inside tar:

```show
title: "Extracting one member"
text: "Step through tar -xzf backup/site-2026-12-01.tar.gz site/deploy.sh, run in /srv as root."
simplifies: "tar reads the whole compressed stream to find the member; only the member it keeps is drawn."
stage:
  nodes:
    archive: {at: [40, 130], icon: "📦", label: "site-2026-12-01.tar.gz"}
    tar: {at: [280, 130], icon: "⚙", label: "tar -x as root"}
    deploy: {at: [520, 40], icon: "📄", label: "site/deploy.sh"}
    index: {at: [520, 230], icon: "📄", label: "site/index.html"}
  links:
    - archive-tar
    - tar-deploy
    - tar-index
tables:
  "site/deploy.sh on disk":
    columns: [field, value]
    rows:
      - [size, "5"]
      - [mode, rw-r--r--]
      - [owner, alice]
simulate:
  - caption: "tar decompresses the stream and reads header after header, skipping every member whose name isn't site/deploy.sh."
    send: [{from: archive, to: tar, label: "headers", color: "#1c7ed6"}]
  - caption: "It writes the member's 106 bytes over the broken file, then sets the mode and owner from the header, as root may."
    send: [{from: tar, to: deploy, label: "106 bytes", color: "#2b8a3e"}]
    tables: {"site/deploy.sh on disk": {set: [[size, "106"], [mode, rwxr-x---], [owner, alice]]}}
  - caption: "index.html wasn't named, so it keeps alice's new opening hours."
    ports: {index:tar: {text: "untouched", tone: ok}}
```

**Task 2.** Write the names of the two files that differ from the backup into `/root/answers/changed`, one per line (with or without `site/`):

```bash on:srv1
cd /srv
tar -dzf backup/site-2026-12-01.tar.gz
printf '%s\n' FIRST SECOND > /root/answers/changed
```

`FIRST` and `SECOND` are placeholders: replace them with the two file names before you press Enter on the last line. `printf '%s\n' A B` prints each word on its own line, and `>` writes that output into the file.

**Task 3.** Restore only `deploy.sh` from the 1 December backup, then check its owner, mode and content, and compare again:

```bash on:srv1
cd /srv
tar -xzvf backup/site-2026-12-01.tar.gz site/deploy.sh
ls -l site
cat site/deploy.sh
tar -dzf backup/site-2026-12-01.tar.gz
```

- `tar -xzvf ARCHIVE site/deploy.sh`: extract (`-x`) from the gzip archive, printing each name (`-v`), but only the member named `site/deploy.sh`. It lands at `/srv/site/deploy.sh` because you are in `/srv`.
- `ls -l site` and `cat site/deploy.sh`: check the owner, mode, date and content of the restored file.
- The last line compares again, to see what still differs.

### What happened

The first comparison, and `echo $?`:

```text
site/index.html: Mod time differs
site/index.html: Contents differ
site/deploy.sh: Mode differs
site/deploy.sh: Mod time differs
site/deploy.sh: Size differs
1
```

Each line names a member and one way it differs from the disk. "Mod time" is the modification time. For `index.html`, `tar -d` read the member's content and compared it byte by byte, so it caught the change although the size is the same. That answers the prediction: `index.html` and `deploy.sh`. The final `1` is tar's exit status: for `tar -d`, `1` means "differences found", and `0` would mean none.

After the restore, `tar -v` printed the one name it extracted, then `ls -l` and the second comparison (the listing below is cut to the two files that matter, and the four lines `cat` printed are left out):

```text
site/deploy.sh
total 20
-rwxr-x--- 1 alice alice  106 Dec  1 18:00 deploy.sh
-rw-r--r-- 1 alice alice   45 Dec 15 16:21 index.html
site/index.html: Mod time differs
site/index.html: Contents differ
```

`deploy.sh` is back: owner `alice`, mode `rwxr-x---`, 106 bytes, and even its 1 December modification time. All of that came from its header. `index.html` still has the new opening hours, and it is now the only difference. Had you extracted without naming a member, tar would have put the old home page back too. That's the mistake Task 1's backup protects you from.

```quiz
question: "bob, not root, extracts site-2026-12-01.tar.gz in his home. Who owns the extracted deploy.sh?"
choices:
  - text: "bob, because an ordinary user can't give files away"
    correct: true
    why: "Keeping the archive's owners is the default only for the superuser; for anyone else the files are theirs."
  - text: "alice, as recorded in the header"
    why: "Only root may create files owned by someone else; tar can't do it for bob."
  - text: "root, who made the archive"
    why: "The archive file's owner doesn't matter; the headers say alice, and bob's tar uses bob."
```

## Part 3 — Four compressors on one log

### The idea

All four compressors do the same basic thing: they find byte patterns that repeat and write them down more briefly. They differ in how hard they look. Looking harder can make a smaller file, but takes longer. Which one makes the smallest file depends on the data, so you measure on your own data rather than trust a reputation.

| Tool | Method (from its manual page) | Default level | Suffix | tar letter |
|---|---|---|---|---|
| `gzip` | Lempel-Ziv 1977 (LZ77) coding | 6 of 9 | `.gz` | `-z` |
| `bzip2` | Burrows-Wheeler block sorting and Huffman coding | 9 (900 k blocks) | `.bz2` | `-j` |
| `xz` | LZMA2 (Lempel-Ziv-Markov chain algorithm, version 2) | 6 of 9 | `.xz` | `-J` |
| `zstd` | Zstandard | 3 of 19 | `.zst` | `--zstd` |

The "level" is how hard the tool tries: a higher number means smaller output and more time. Each tool adds its suffix to the file name.

`gzip`, `bzip2` and `xz` replace the file with the compressed one unless you add `-k` (keep). `zstd` keeps the original by default (zstd(1)), so `-k` changes nothing for it, but it does no harm. All four keep the original's modification time on the new file, as the outputs below show.

```show
title: "One log, four compressors"
text: "Step through the four results on the same 1948948-byte access.log, as measured in this lab."
simplifies: "Sizes are from ls -l after Task 4; the times are from bash's time on srv1, two runs each, and depend on the machine."
scene:
  type: table
  from: "shell-environment-archives, gzip/bzip2/xz/zstd on pyite/linux (README, Task 4)"
tables:
  "access.log, 1948948 bytes":
    columns: [tool, size (bytes), of the original, time]
    rows: []
simulate:
  - caption: "gzip, at its default level 6, writes access.log.gz: 183113 bytes in 0.017 s."
    tables: {"access.log, 1948948 bytes": {set: [[gzip, "183113", "9.4%", "0.017 s"]]}}
  - caption: "bzip2 sorts the text in blocks (block sorting), which groups the log's many similar lines together: 103740 bytes, but it takes 0.14 s."
    tables: {"access.log, 1948948 bytes": {set: [[bzip2, "103740", "5.3%", "0.14 s"]]}}
  - caption: "xz, often called the strongest, comes second on this log: 143892 bytes in 0.36 s, the slowest of the four."
    tables: {"access.log, 1948948 bytes": {set: [[xz, "143892", "7.4%", "0.36 s"]]}}
  - caption: "zstd at its default level 3 makes the largest file, 211663 bytes, and is the fastest by far: 0.005 s."
    tables: {"access.log, 1948948 bytes": {set: [[zstd, "211663", "10.9%", "0.005 s"]]}}
  - caption: "On this log bzip2 is smallest and zstd fastest. xz -dc access.log.xz | cmp - access.log printed same: the round trip gave back the exact bytes."
    mark: {"access.log, 1948948 bytes": {bzip2: {"size (bytes)": ok}, zstd: {time: ok}}}
```

**Predict.** `xz` is often called the strongest of the four. Will it win on this web server log?

**Task 4.** Compress `/srv/logs/access.log` with each tool, keeping the original, compare the sizes, check one round trip, and write the tool with the smallest file into `/root/answers/smallest`:

```bash on:srv1
cd /srv/logs
gzip -k access.log
bzip2 -k access.log
xz -k access.log
zstd -q -k access.log
ls -l
xz -dc access.log.xz | cmp - access.log && echo same
```

Type your answer line yourself, your answer in place of `TOOL`: `echo TOOL > /root/answers/smallest`

Line by line:

- `gzip -k access.log`, `bzip2 -k ...`, `xz -k ...`: compress, keeping (`-k`) the original. Each writes `access.log` plus its suffix.
- `zstd -q -k access.log`: the same with zstd. `-q` (quiet) turns off the progress and summary lines zstd prints by default.
- `ls -l`: the five files side by side, sizes in bytes in the fifth column.
- `xz -dc access.log.xz | cmp - access.log && echo same`: the round-trip check. `xz -d` decompresses and `-c` writes the result to standard output instead of a file. The pipe `|` hands it to `cmp`, where `-` means "read this input from the pipe". `cmp` compares the two byte by byte and prints nothing when they are equal. `&&` runs `echo same` only if `cmp` succeeded (exit status 0).
- `echo TOOL > /root/answers/smallest`: `TOOL` is a placeholder. Read the sizes from `ls -l` first, then replace it with the winning tool's name (for example `gzip`).

Run the block once. The three older tools won't overwrite a compressed file that already exists; to start again, remove the compressed copies with `rm /srv/logs/access.log.*` (the pattern matches only names with something after `access.log.`, so the log itself stays).

### What happened

```text
-rw-r--r-- 1 root root 1948948 Dec 15 16:21 access.log
-rw-r--r-- 1 root root  103740 Dec 15 16:21 access.log.bz2
-rw-r--r-- 1 root root  183113 Dec 15 16:21 access.log.gz
-rw-r--r-- 1 root root  143892 Dec 15 16:21 access.log.xz
-rw-r--r-- 1 root root  211663 Dec 15 16:21 access.log.zst
same
```

Measured in this lab, on this generated log (the lab writes the same log on every start):

| Tool | Size (bytes) | Of the original | Time to compress |
|---|---|---|---|
| `bzip2` | 103740 | 5.3% | 0.14 s |
| `xz` | 143892 | 7.4% | 0.36 s |
| `gzip` | 183113 | 9.4% | 0.017 s |
| `zstd` | 211663 | 10.9% | 0.005 s |

"Of the original" is the compressed size divided by 1948948: bzip2's 103740 bytes is 5.3% of the log. The times come from bash's `time` command on `srv1`, two runs each, and depend on the machine.

So, to the prediction: no, `bzip2` won, not `xz`. bzip2's block sorting groups the log's many similar lines together, which suits text like this. `zstd` at its default level made the largest file, but it was about thirty times faster than `bzip2` (0.005 s against 0.14 s). Asked to try harder, `zstd -19` made 141251 bytes here, close to `xz`.

`cmp` printed nothing and `echo` printed `same`, so decompressing gave back the exact original, byte for byte.

For an archive, you pick the compressor with tar's letter (`-z`, `-j`, `-J`, `--zstd`). On extract, GNU tar recognizes the format by itself, so `tar -xf site.tar.zst` works without `--zstd`.

```quiz
question: "You must compress a 20 GB log every hour on a busy server, and disk is cheap. Which result from this lab matters most?"
choices:
  - text: "zstd's speed: it compressed fastest, at a size close to gzip's"
    correct: true
    why: "When time and CPU matter more than the last few percent, the fast compressor wins; measure on your data."
  - text: "bzip2's size: it is always the smallest"
    why: "It was smallest on this log; on other data xz or zstd -19 often beats it. Always measure."
  - text: "None: all compressors take the same time"
    why: "Measured here, xz took about seventy times as long as zstd on the same file."
```

## Verify

```console
labctl check shell-environment-archives
```

The **Checks** panel runs the same checks.

## Security lens

- An archive is only as private as its own mode: anyone who can read `site-2026-12-01.tar.gz` can read `secrets.conf` inside it. `chmod 600` backups, or keep them in a directory only root can enter.
- An archive from somewhere else can hold names that climb out of the directory (`../../etc/cron.d/x`) or links pointing elsewhere. List it with `tar -tvf` before extracting, and extract into an empty directory.
- Extracting as root keeps the archive's owners and modes: a hostile archive extracted by root can plant a root-owned file with any mode. Extract untrusted archives as an ordinary user.
- A backup you never compared or restored isn't a backup yet: `tar -d` and a test restore of one file, as in Part 2, prove it.

## Further consideration

1. `tar -d` compared content, modes and times. What would it miss that matters for a restore, such as a file that was deleted from the site after the backup?
2. You keep 30 days of nightly backups. How would you choose between `gzip`, `xz` and `zstd` for them, and what would you measure first?

## Reference

- [GNU tar manual](https://www.gnu.org/software/tar/manual/tar.html): creating, listing, comparing (`--diff`) and extracting, short options written together, `-C`, `-O`, removing the leading `/`, member names, compression options and detection on extract (all Parts)
- [tar(1)](https://man7.org/linux/man-pages/man1/tar.1.html): `--same-owner` and `--preserve-permissions`, "default for superuser" (Concepts, Part 2)
- [GNU tar manual, "Basic Tar Format"](https://www.gnu.org/software/tar/manual/html_node/Standard.html): the header fields and 512-byte blocks (Concepts, Part 1)
- [RFC 1952](https://www.rfc-editor.org/rfc/rfc1952): the gzip file format, its operating-system field and the original size stored modulo 2^32 (Part 1)
- [gzip(1)](https://man7.org/linux/man-pages/man1/gzip.1.html) and the [GNU gzip manual](https://www.gnu.org/software/gzip/manual/gzip.html): Lempel-Ziv coding, default level 6, `-k` (Part 3)
- [bzip2(1)](https://manpages.debian.org/trixie/bzip2/bzip2.1.en.html): Burrows-Wheeler block sorting and Huffman coding, 900 k blocks by default (Part 3)
- [xz(1)](https://manpages.debian.org/trixie/xz-utils/xz.1.en.html): LZMA2, the default preset 6, `-d` and `-c` (Part 3)
- [zstd(1)](https://manpages.debian.org/trixie/zstd/zstd.1.en.html): Zstandard, default level 3 of 19, source files kept by default, `-q` (Part 3)
- [cmp(1)](https://man7.org/linux/man-pages/man1/cmp.1.html): byte-by-byte comparison, silent when the files are equal (Part 3)
