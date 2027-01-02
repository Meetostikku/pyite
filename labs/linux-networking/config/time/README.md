# Time: chrony as a client, and timedatectl

## Introduction

**What it is.** A server needs a clock that is right, and stays right, without anyone watching it. The
**Network Time Protocol (NTP)** does that by asking a time server, and **chrony** is the program that speaks it on
Debian and Red Hat Enterprise Linux. `hostnet-primer` tells why the clock is part of the network at all: logs,
certificates and logins all depend on it. This lab makes a real server follow the site's time server.

**Where it came from.** NTP has lasted well. The first version ran in 1985. Its packet header and its calculation of
delay and offset were published as Request for Comments (RFC) 958, and they are still there in version 4
([Wikipedia, "Network Time Protocol"](https://en.wikipedia.org/wiki/Network_Time_Protocol)). David Mills of the
University of Delaware is the first author named on RFC 5905, the version 4 standard of June 2010.

Richard Curnow originally wrote chrony. The Linux Foundation lists it among the NTP implementations
written from scratch
([Linux Foundation, 2017](https://www.linuxfoundation.org/blog/blog/cii-audit-identifies-secure-ntp-implementation)).

**Where this lab fits.** This is the fifth and last lab of the series on persistent network configuration. It
uses the name `ns1`, which `hostnet-config-name-resolution` made resolvable, and
`services-reading-network-time` works through NTP's arithmetic if you want the messages in detail. After this
series, `hostnet-reading-routing` explains how the kernel picks a route.

## Before you start

- `services-reading-network-time`: the Network Time Protocol's messages, strata and the arithmetic of offset and
  delay.
- `hostnet-config-name-resolution`: `ns1`'s name, which `srv1` can resolve now.
- The Linux systemd module: what a service is, and what it means to start or enable one.

## Scenario

`srv1` is nearly ready. Its time service is still Debian's default: chrony, switched off, and set to ask the
public pool of time servers on the Internet. The company's servers aren't allowed to reach the Internet. The
site has its own time server, `ns1`.

You do two separate jobs:

1. Point `srv1`'s chrony at `ns1`, start it at boot, and read what it reports.
2. Set the time zone the operations team in Berlin works in.

Along the way you keep apart the two things people mix up: the clock and the zone.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, chrony 4.6.1) | the server you configure | `eth1` `192.168.1.10/24` |
| `r1` | FRRouting (FRR) | the site router | `eth1` `192.168.1.1/24`, `eth2` `192.168.2.1/24` |
| `ns1` | Linux (Debian 13, chrony) | the site's Domain Name System (DNS) and time server | `eth1` `192.168.2.10/24` |

> **What's real here.** chrony, `chronyc` and `timedatectl` are the real Debian 13 programs, and the time requests
> and replies cross the lab's network as real packets. Three things differ from a real site:
>
> - **No Internet, so a local time source.** PYITE runs without Internet access, so nothing in the lab can reach a
>   public time server. `ns1` has no upstream server either: it serves its own clock and gives itself a stratum,
>   its level among time servers (Concepts explains it), with its `local stratum` line (chrony.conf(5)).
>   The lab picks that stratum when it starts, somewhere from 4
>   to 11, so the number you read in Task 2 is your own; in the run shown in this workbook it was 10. A real
>   site's time server would itself follow better sources, such as public servers or a satellite receiver.
> - **One clock for every node.** All lab nodes are containers on one virtual machine. Containers share its kernel,
>   and therefore its clock. A chrony allowed to steer that clock would steer it for every lab at once. So
>   chronyd runs here with `-x`: "This option disables the control of the system clock. chronyd will not try to
>   make any adjustments of the clock" (chronyd(8)). It still asks its server, measures the offset (how far the
>   clock is from the server's) and reports it, which is everything this lab looks at. On a real server, drop the `-x`.
> - **Tiny offsets.** Because `srv1` and `ns1` read the same clock, the offsets you see are microseconds. A real
>   server that had never been synchronized could start seconds or minutes off.

## Concepts for this lab

### Why a server's clock matters

Every log line carries a time stamp. A server whose clock is off by minutes writes logs nobody can line up with
the firewall's or the application's.

Certificates have a validity period, checked against the local clock. Kerberos, the login protocol of Active
Directory, refuses requests whose time differs from the server's by more than five minutes by default (Kerberos
documentation, `clockskew` in krb5.conf). So a server's clock needs to be right, and kept right, without anyone
watching it.

**Why would a login care about the time?** Because of replays. Someone who records a valid login request could
send the same bytes again later. A Kerberos server guards against that by remembering the requests it has
recently seen, and rejecting repeats. It can't remember them forever, so it needs a point after which a request is
simply too old. That is what the clocks are for: with roughly matching time, the server's memory only has to
reach back a few minutes ([RFC 4120 §1.6](https://www.rfc-editor.org/rfc/rfc4120.html#section-1.6)).

The cost is the one you see here. Let a clock drift past the limit, and correct passwords stop working, with nothing wrong
with the password.

### NTP and strata

The **Network Time Protocol (NTP)** keeps a clock right by asking a server for its time. The question and answer
travel over the User Datagram Protocol (UDP), port 123. The client allows for how long the answer took to arrive,
so a slow network doesn't make the clock wrong (the NTP standard, RFC 5905). The network time reading named in
"Before you start" works through that arithmetic.

It helps to see why this needs a protocol at all. Asking for the time over a network is like asking by letter:
the answer was right when it was written, and it is out of date when you read it. NTP's trick is to write down
the time at each end of each trip, so the client can work out how old the answer is.

Servers form layers called **strata**, like a family tree of who learned the time from whom. A server with a
reference clock attached (a satellite receiver, an atomic clock) is stratum 1. A server that follows it is
stratum 2, and so on (chronyc(1), `tracking`). A client takes the stratum of its server plus one.

The number does two jobs, in the lesson's own reading. It spreads the load, since a few precise clocks can serve
the world only if most hosts ask somebody further down. And it guards against circles. Suppose server A follows B
while B follows A: they would agree perfectly and could both be wrong.

The standard wants the network of servers arranged to avoid such timing loops, along the shortest paths from the
primary servers ([RFC 5905 §3](https://www.rfc-editor.org/rfc/rfc5905.html#section-3)). The stratum counts those
steps. A second help is the **reference ID**, which names the server a host follows and "can be used to detect
timing loops" ([RFC 5905 §7.3](https://www.rfc-editor.org/rfc/rfc5905.html#section-7.3)). You will read both in
Part 2.

A stratum is a distance, not a grade. The standard says accuracy gets worse as the number grows, depending on the
network path and the clock. But a nearby stratum 3 server can still serve you better than a stratum 1 server at
the far end of a crowded link.

### chrony: the daemon and the command

**chrony** is the NTP implementation Debian and Red Hat Enterprise Linux ship. It has two halves:

- `chronyd` is the daemon, the background service that talks to servers and looks after the clock.
- `chronyc` is the command you type to ask the daemon what it is doing.

**Why another program?** An NTP daemon called ntpd already existed. chrony was written from scratch rather than
derived from it
([Linux Foundation, 2017](https://www.linuxfoundation.org/blog/blog/cii-audit-identifies-secure-ntp-implementation)).
The project's own comparison lists what it does better:

- it works usefully when access to the time source is intermittent;
- it can usually synchronize faster;
- it adapts quickly when the clock's rate suddenly changes, for example with the temperature of the crystal
  oscillator ([chrony project, comparison](https://chrony-project.org/comparison.html)).

Bear in mind that this is the project describing itself. The same page says what it gives up: ntp supports all
operating modes from RFC 5905, including broadcast, which chrony's client side does not.

In normal operation `chronyd` does not jump the clock. It **slews** it instead: runs it slightly fast or slow until
the offset is gone, so small corrections never make time go backwards for programs. It can still step the clock, which
may move time backwards when the clock is ahead. Debian's file has `makestep 1 3`, which lets it
**step** (jump) the clock, but only in its first three updates and only for an offset over one second. That is
for a server that boots with a badly wrong clock (chrony.conf(5), `makestep`).

**Why so careful?** This is the lesson's own reasoning. Programs assume that later means later. If the clock jumps
back ten seconds, a file can be older than the one it was made from, a log can run backwards, and a scheduled job
can run twice. Slewing avoids all that, and what it costs is time: a clock that is hours off would take far too
long to bring back gently. So the rule is a compromise. Jump while the server is starting and little depends on the
clock yet, and after that only glide.

The limit helps security as well. The project's answers to common questions note that restricting
steps reduces the damage an attacker could do to the clock
([chrony project, frequently asked questions](https://chrony-project.org/faq.html)).

chronyd learns its servers from lines in `/etc/chrony/chrony.conf`:

| `chrony.conf` line | Meaning (chrony.conf(5)) |
|---|---|
| `server NAME iburst` | one server; `iburst` sends a burst of 4–8 requests at start so the first update comes sooner |
| `pool NAME iburst` | a name that resolves to several servers; chrony uses a few of them |
| `sourcedir DIR` | read more `server`/`pool` lines from `DIR/*.sources`; `chronyc reload sources` rereads them |

### The clock and the time zone

The Linux kernel keeps one clock, in Coordinated Universal Time (UTC): seconds since 1970. The **time zone** is
only how that number is printed.

`/etc/localtime` points at a rule file in `/usr/share/zoneinfo`. Programs use it to turn UTC into local time,
summer time included (tzfile(5)). `timedatectl` shows both the clock and the zone, and sets the zone
(timedatectl(1)).

Changing the zone never changes the clock. It is like changing the language on a clock's face: the hands don't
move. Servers often stay on UTC so that logs from everywhere sort together, but a team may want its local zone.

Keeping the two apart saves the machine from politics. When a government moves the date of summer time, no clock
has to change, only a rule file. It also removes an old annoyance. In autumn, local clocks run through the same
hour twice, so "02:30" is ambiguous, while UTC simply counts on.

<details class="deeper"><summary>Going deeper: who writes the rule files</summary>

The rules come from the time zone database, a volunteer project whose origins go back to 1986 or earlier. Arthur
David Olson founded it, and people still call it the Olson database. Paul Eggert designed the naming scheme you
will use in Part 2: an area, then usually a city.

The scheme avoids country names for a good reason: borders and governments change, and a name built on them
wouldn't last. In October 2011, the Internet Corporation for Assigned Names and Numbers (ICANN) took on
responsibility for maintaining the database
([Wikipedia, "tz database"](https://en.wikipedia.org/wiki/Tz_database)).

The practical lesson is that these files need updates like any other software. A server that never gets them will
one day be an hour wrong in local time, while its UTC clock is perfect.

</details>

## Part 1 — chrony, pointed at the site's server

### The idea

Debian's `chrony.conf` names `2.debian.pool.ntp.org` and reads more sources from `/etc/chrony/sources.d/`. You
make two changes:

1. Comment out the pool line, so chronyd stops trying the Internet.
2. Add `ns1` in a file of its own in `sources.d/`.

That way the package's own file needs only one small change. Then you start chronyd and watch it pick its source.

**What the pool is.** A fresh system has to ask somebody, and for a long time many asked the few famous stratum 1
servers. The pool was started after a discussion about abuse of those servers. It is a group of volunteers' servers
behind shared DNS names
([Wikipedia, "NTP pool"](https://en.wikipedia.org/wiki/NTP_pool)). It is a sensible default for a computer whose
owner has no time server. A company that has one gains by using it. The firewall can stay closed, and all the
servers follow the same source, so their logs agree with each other even if that source is slightly off.

<details class="deeper"><summary>Going deeper: who started the pool</summary>

Adrian von Bidder started it in January 2003
([Wikipedia, "NTP pool"](https://en.wikipedia.org/wiki/NTP_pool)).

</details>

**What one server costs you.** With a single source, the client has to believe whatever it hears. The project
recommends at least three servers for reliable operation
([chrony project, frequently asked questions](https://chrony-project.org/faq.html)). The lesson's own reasoning
for the number: with two that disagree, you know there is a problem but not which one to trust. This lab has one
because the site has one.

**Predict.** chronyd asks `ns1` in a burst of requests at start, and keeps a record of the last eight answers. A
few seconds after it starts, how many of those eight will show a reply? Think about it before stepping through
the card.

```show
title: "chronyd's first minute"
text: "Step through chronyd starting with server 192.168.2.10 iburst."
simplifies: "The burst is drawn as one exchange; it is 4 or more requests, about two seconds apart."
tables:
  "srv1: chronyc sources":
    columns: [source, state, reach]
    rows:
      - ["192.168.2.10", "? (no reply yet)", "0"]
simulate:
  - caption: "chronyd starts and, because of iburst, sends its first requests at once to UDP port 123 on ns1. It has no answer yet, so the source is marked ? (not usable)."
    send: [{path: [srv1, r1, ns1], label: "NTP request", color: "#1971c2"}]
  - caption: "ns1 answers with its time and its stratum, 10 in this run (its local stratum line). Each reply sets one bit of the reach register, which chronyc prints in octal: 17 is four replies."
    send: [{path: [ns1, r1, srv1], label: "NTP reply, stratum 10", color: "#2b8a3e"}]
    tables: {"srv1: chronyc sources": {set: [["192.168.2.10", "* (current best)", "17 (octal: 4 replies)"]]}}
  - caption: "After the burst, chronyd selects ns1, takes the next stratum itself (11 here) and polls every 64 seconds (Poll 6 = 2^6). srv1 now follows the site's server, with no Internet involved."
    ports: {srv1:eth1: {text: "stratum 11", tone: ok}}
```

**Task 1.** Replace the pool with `ns1`, start chronyd now and at every boot, and read its sources:

```bash on:srv1
grep -E '^(pool|server|sourcedir)' /etc/chrony/chrony.conf
sed -i 's/^pool /#pool /' /etc/chrony/chrony.conf
printf 'server 192.168.2.10 iburst\n' > /etc/chrony/sources.d/ns1.sources
systemctl enable --now chrony.service
sleep 12
chronyc -n sources
```

Line by line:

| Command | What it does |
|---|---|
| `grep -E '^(pool\|server\|sourcedir)' …` | shows the lines that start with `pool`, `server` or `sourcedir`: where chronyd gets its servers today |
| `sed -i 's/^pool /#pool /' …` | edits the file in place (`-i`): puts a `#` in front of every line starting `pool `, which makes it a comment |
| `printf '…' > /etc/chrony/sources.d/ns1.sources` | writes the one-line file that names `ns1` by address |
| `systemctl enable --now chrony.service` | starts chronyd at every boot (`enable`) and right now (`--now`) |
| `sleep 12` | waits 12 seconds, so the burst has time to finish |
| `chronyc -n sources` | lists chronyd's sources; `-n` prints addresses without looking up their names |

```text
pool 2.debian.pool.ntp.org iburst
sourcedir /run/chrony-dhcp
sourcedir /etc/chrony/sources.d
Synchronizing state of chrony.service with SysV service script with /usr/lib/systemd/systemd-sysv-install.
Executing: /usr/lib/systemd/systemd-sysv-install enable chrony
Created symlink '/etc/systemd/system/chronyd.service' → '/usr/lib/systemd/system/chrony.service'.
Created symlink '/etc/systemd/system/multi-user.target.wants/chrony.service' → '/usr/lib/systemd/system/chrony.service'.
MS Name/IP address         Stratum Poll Reach LastRx Last sample
===============================================================================
^* 192.168.2.10                 10   6    17     6  -3115ns[  -28us] +/-  102us
```

How to read it:

- **The first three lines** are the `grep`: one pool on the Internet, and two directories of extra sources.
- **The `systemctl` lines** say that `enable` also updated Debian's older-style start script, made
  `chronyd.service` another name for `chrony.service`, and linked the service into the normal boot.
- **The table** has one row per source. Its columns (chronyc(1)):

| Column | Value | Meaning |
|---|---|---|
| `MS` | `^*` | `^` is a server (not a peer or a local clock); `*` is the source chronyd currently follows |
| `Name/IP address` | `192.168.2.10` | `ns1` |
| `Stratum` | `10` | `ns1`'s stratum (yours may differ: the lab picks it at start) |
| `Poll` | `6` | how often chronyd asks, as a power of two: 2⁶ = 64 seconds |
| `Reach` | `17` | which of the last eight requests got a reply, in octal |
| `LastRx` | `6` | seconds since the last reply |
| `Last sample` | `-3115ns[  -28us] +/-  102us` | the offset from `ns1` at the last reply; the value in brackets is the offset as measured, the one before it is adjusted for anything chronyd has done to the clock since, and `+/-` is the margin of error |

If chronyd is already running when you add a `.sources` file, `chronyc reload sources` reads it without a
restart. `chronyc -n sources -v` prints a legend above the table.

### What happened

**chronyd chose ns1.** The `*` in `^*` means `ns1` is the source chronyd follows.

**Reach answers the prediction.** The reach register remembers the last eight polls as eight bits, printed in
octal. `17` in octal is binary `1111`: four replies to four requests, the `iburst`. A healthy source reaches `377`,
eight of eight (chronyc(1)).

It looks like an odd way to report success, but eight bits say more than "up" or "down". Each poll shifts the row
one place to the left, and a reply sets the new bit on the right. So you can read recent history from it. Zeros on
the right mean the replies stopped lately; zeros scattered through the row mean packets are being lost now and
then. The standard calls a server reachable as long as any of the eight bits is set
([RFC 5905 §9.2](https://www.rfc-editor.org/rfc/rfc5905.html#section-9.2)). One lost packet therefore never costs
you your time source.

**The offset is tiny.** The last sample says `srv1`'s clock was 3 microseconds off `ns1`'s, give or take 102.
That's unsurprising, since in this lab they are the same clock.

**The leftover line.** `sourcedir /run/chrony-dhcp` is there, Debian's file says, for time sources learned from the
Dynamic Host Configuration Protocol (DHCP). Nothing puts any there in this lab.

```show
title: "What chronyc reports once ns1 is the source"
text: "Step through Task 1's sources list and Task 2's tracking report on srv1."
simplifies: "Output from this lab's run; the tracking report is cut to its first lines, and the enable messages are left out."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "hostnet-config-time Tasks 1 and 2 on srv1 (this lab's run)"}
simulate:
  - caption: "Before Task 1, chrony's only server line is the Internet pool. sources.d is where Task 1 drops its own file."
    run:
      cmd: "grep -E '^(pool|server|sourcedir)' /etc/chrony/chrony.conf"
      out: |
        pool 2.debian.pool.ntp.org iburst
        sourcedir /run/chrony-dhcp
        sourcedir /etc/chrony/sources.d
      hl: {"pool 2.debian.pool.ntp.org": warn}
  - caption: "Twelve seconds after the start, the burst is done. ^* means a server (^) that chronyd selected as its current best (*). Stratum 10 is ns1's own level in this run; Poll 6 means every 2^6 = 64 seconds; Reach 17 (octal) means the last four requests were all answered."
    run:
      cmd: chronyc -n sources
      out: |
        MS Name/IP address         Stratum Poll Reach LastRx Last sample
        ===============================================================================
        ^* 192.168.2.10                 10   6    17     6  -3115ns[  -28us] +/-  102us
      hl: {"^* 192.168.2.10": ok, "17": info}
  - caption: "tracking is chronyd's report on srv1's own clock. It follows ns1 (Reference ID C0A8020A is 192.168.2.10 in hex) and is one level below it, stratum 11 in this run. srv1's clock is 0.000045 seconds (45 microseconds) behind ns1's time."
    run:
      cmd: chronyc tracking
      out: |
        Reference ID    : C0A8020A (ns1.lab.example)
        Stratum         : 11
        Ref time (UTC)  : Tue Dec 15 17:05:24 2026
        System time     : 0.000045440 seconds slow of NTP time
        Last offset     : -0.000025300 seconds
      hl: {"C0A8020A (ns1.lab.example)": ok, "Stratum         : 11": ok, "0.000045440 seconds slow": info}
```

```quiz
question: "A week later chronyc sources shows Reach 0 for ns1, and ^? instead of ^*. What does that tell you?"
choices:
  - text: "None of the last eight polls got a reply: ns1 is unreachable or not answering on UDP 123"
    correct: true
    why: "The reach register shifts in a 0 for every missed reply; 0 means eight misses in a row, and ? means unusable."
  - text: "srv1's clock has drifted too far for ns1 to answer"
    why: "An NTP server answers any client it allows, whatever the client's clock says."
  - text: "chronyd has stopped running"
    why: "Then chronyc couldn't print the table at all; it asks the running daemon."
```

## Part 2 — Reading tracking, and setting the zone

### The idea

The two `chronyc` reports answer different questions:

- `chronyc sources` is about the servers: which ones, and how they answer.
- `chronyc tracking` is about `srv1`'s own clock: whom it follows, at which stratum, and how far off it is.

Then the zone. `timedatectl set-timezone` changes how times are printed and nothing else. You prove it by
printing the clock in UTC before and after.

**Predict.** Task 2 runs `chronyc tracking`, `date`, `date -u` and `ls -l /etc/localtime`, and repeats some of
them after the change. Which outputs will differ after the change, and which will be the same? Would
`chronyc tracking` notice anything?

**Task 2.** Read chronyd's view of the clock and write the stratum `srv1` reports into `/root/answers/stratum`,
then set the zone to `Europe/Berlin` and compare:

```bash on:srv1
chronyc tracking
date; date -u
ls -l /etc/localtime
timedatectl set-timezone Europe/Berlin
timedatectl
ls -l /etc/localtime
date; date -u
```

What each command shows:

- `chronyc tracking`: chronyd's report on `srv1`'s own clock.
- `date` prints the time in the current zone; `date -u` prints it in UTC.
- `ls -l /etc/localtime` shows which zone file the link points at.
- `timedatectl set-timezone Europe/Berlin` repoints the link. `Europe/Berlin` is a file name under
  `/usr/share/zoneinfo`.
- `timedatectl` on its own prints the status: local time, UTC, zone and synchronization.

```text
Reference ID    : C0A8020A (ns1.lab.example)
Stratum         : 11
Ref time (UTC)  : Tue Dec 15 17:05:24 2026
System time     : 0.000045440 seconds slow of NTP time
Last offset     : -0.000025300 seconds
RMS offset      : 0.000025300 seconds
Frequency       : 0.000 ppm slow
Residual freq   : -9.451 ppm
Skew            : 1000000.000 ppm
Root delay      : 0.000200754 seconds
Root dispersion : 6.704336166 seconds
Update interval : 2.0 seconds
Leap status     : Normal
Tue Dec 15 17:05:38 UTC 2026
Tue Dec 15 17:05:38 UTC 2026
lrwxrwxrwx 1 root root 27 Nov 23 00:00 /etc/localtime -> /usr/share/zoneinfo/Etc/UTC
               Local time: Tue 2026-12-15 18:05:38 CET
           Universal time: Tue 2026-12-15 17:05:38 UTC
                 RTC time: n/a
                Time zone: Europe/Berlin (CET, +0100)
System clock synchronized: yes
              NTP service: active
          RTC in local TZ: no
lrwxrwxrwx 1 root root 35 Dec 15 18:05 /etc/localtime -> ../usr/share/zoneinfo/Europe/Berlin
Tue Dec 15 18:05:38 CET 2026
Tue Dec 15 17:05:38 UTC 2026
```

How to read the `tracking` lines this lab uses (chronyc(1)):

| Line | Meaning |
|---|---|
| `Reference ID` | the server `srv1` follows: `C0A8020A` is `192.168.2.10` in hexadecimal (C0 = 192, A8 = 168, 02 = 2, 0A = 10) |
| `Stratum` | `srv1`'s own stratum: one more than `ns1`'s (10 in this run, so 11) |
| `System time` | how far the clock is from what chronyd believes is true |
| `Frequency` | how fast or slow chronyd thinks the clock runs, in parts per million (ppm) |
| `Skew` | how uncertain that frequency estimate is |
| `Root dispersion` | the accumulated uncertainty back to the top of the chain of servers |
| `Leap status` | `Normal`: no leap second pending, and the clock is synchronized |

<details class="deeper"><summary>Going deeper: the other tracking lines</summary>

`Ref time (UTC)` is when the last measurement from the source was processed. `Last offset` is the offset found at
the last clock update, and `RMS offset` a long-term average of it (RMS is root mean square). `Residual freq` is the
difference between what the source suggests and the frequency chronyd is using. `Root delay` is the total network
round trip back to the stratum 1 at the top of the chain. `Update interval` is the time between the last two
updates. All of these are described under `tracking` in chronyc(1).

</details>

Now write down the `Stratum` line's number from your own `chronyc tracking`. Type the line yourself, with your
number in place of `STRATUM`:

```text
echo STRATUM > /root/answers/stratum
```

The check asks chronyd again: your number must be the stratum `chronyc tracking` shows, and the Reference ID
must still be `ns1`'s.

In the `timedatectl` block, the Central European Time (CET) zone is shown as `+0100`, one hour ahead of UTC.

`TZ=America/New_York date` prints the same instant in another zone for one command only, and
`timedatectl list-timezones` lists the zone names (482 of them here).

### What happened

**Tracking.** `srv1` follows `ns1.lab.example` at stratum 11, one more than its server's 10. Your two numbers
may be different ones, but they are always one apart. Root dispersion is large
here because `ns1` has no real reference behind it (chronyc(1)). `Frequency 0.000 ppm` and the huge `Skew` are
what `-x` looks like: chronyd measures but never corrects, so it has learned nothing about the clock's drift.

On a real server, that frequency line is where much of the work shows. Every computer's clock runs a little fast
or slow, and correcting it again and again without asking why would be like topping up a leaking tire. chronyd
works out the *rate* of the error and corrects for that, so the clock stays close even between polls. It can also
save the rate to a file, so that after a restart it doesn't have to learn it all over again (chrony.conf(5)).

**The zone.** The change touched only the link `/etc/localtime` and the way `date` prints. That answers the
prediction: `date` went from `17:05:38 UTC` to `18:05:38 CET`, while `date -u` gave `17:05:38` before and after.
chronyd keeps time in UTC, which didn't move, so `tracking` would have nothing new to report.

**The status lines.** `NTP service: active` is timedatectl seeing chronyd running. `System clock synchronized:
yes` is the kernel's own flag, which here belongs to the virtual machine all nodes share. A container has no
hardware Real-Time Clock (RTC) of its own, hence `RTC time: n/a`.

```show
title: "One clock, three ways to print it"
text: "Step through Task 2 on srv1: the time zone changes how the time is printed, not the clock. Everything here is on srv1; no traffic is involved."
simplifies: "Output from this lab's run; the chronyc tracking report at the start of Task 2 is left out."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "hostnet-config-time Task 2 on srv1 (this lab's run)"}
simulate:
  - caption: "Before the change, the zone is UTC: /etc/localtime links to the Etc/UTC zone file, so local time (date) and UTC (date -u) print the same."
    run:
      cmd: date; date -u; ls -l /etc/localtime
      out: |
        Tue Dec 15 17:05:38 UTC 2026
        Tue Dec 15 17:05:38 UTC 2026
        lrwxrwxrwx 1 root root 27 Nov 23 00:00 /etc/localtime -> /usr/share/zoneinfo/Etc/UTC
      hl: {"Etc/UTC": info}
  - caption: "timedatectl set-timezone Europe/Berlin repoints the link, and timedatectl shows both views of one instant: 18:05:38 CET local is 17:05:38 UTC. Berlin is on Central European Time in December, one hour ahead (+0100)."
    run:
      cmd: timedatectl set-timezone Europe/Berlin; timedatectl
      out: |2
                       Local time: Tue 2026-12-15 18:05:38 CET
                   Universal time: Tue 2026-12-15 17:05:38 UTC
                         RTC time: n/a
                        Time zone: Europe/Berlin (CET, +0100)
        System clock synchronized: yes
                      NTP service: active
                  RTC in local TZ: no
      hl: {"18:05:38 CET": ok, "17:05:38 UTC": info, "Europe/Berlin (CET, +0100)": ok}
  - caption: "The link now points at the Berlin file. date prints Berlin time, date -u prints exactly the UTC time it printed before: the clock itself, which chrony keeps right, was never touched."
    run:
      cmd: ls -l /etc/localtime; date; date -u
      out: |
        lrwxrwxrwx 1 root root 35 Dec 15 18:05 /etc/localtime -> ../usr/share/zoneinfo/Europe/Berlin
        Tue Dec 15 18:05:38 CET 2026
        Tue Dec 15 17:05:38 UTC 2026
      hl: {"Europe/Berlin": ok, "18:05:38 CET": ok, "17:05:38 UTC": info}
```

```quiz
question: "Logs from srv1 (Europe/Berlin) and the firewall (UTC) are an hour apart for the same event. Is one of the clocks wrong?"
choices:
  - text: "Not necessarily: the clocks can agree while the logs print them in different zones"
    correct: true
    why: "The zone changes only how the instant is printed; compare in UTC (date -u, or logs with an offset) before blaming a clock."
  - text: "Yes, srv1's: setting the zone moved its clock an hour"
    why: "timedatectl set-timezone repoints /etc/localtime; date -u printed the same before and after."
  - text: "Yes, the firewall's: everything should use local time"
    why: "UTC is a common choice for exactly this reason; it is a convention, not an error."
```

## Summary

- A server's clock has to be right without anyone watching it: logs are compared by time stamp, and certificates and
  Kerberos logins are checked against the local clock.
- NTP records the time at each end of each trip, so a client can work out how old an answer is before it uses it.
- A stratum counts the steps from a reference clock, and a client takes its server's stratum plus one. It is a
  distance, not a grade.
- In normal operation chronyd slews the clock instead of jumping it, so small corrections never make time go backwards
  for programs. It can still step the clock, which may move time backwards. On Debian it may step only in its first
  three updates.
- You replaced the Internet pool with the site's own server and saw chronyd select it after the burst of requests at
  start.
- The sources report is about the servers and how they answer. The tracking report is about this host's own clock:
  whom it follows, at which stratum, and how far off it is.
- The reach register records the last eight polls as bits printed in octal, so 377 means that all eight were answered.
- Setting the time zone changed only how the time is printed. The time in UTC was the same before and after.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Network Time Protocol (NTP) | keeps a clock right by asking a server for its time and allowing for the trip | NTP and strata |
| Stratum | how many steps a server is from a reference clock | NTP and strata |
| Reference clock | a precise source, such as a satellite receiver or an atomic clock, attached to a stratum 1 server | NTP and strata |
| Reference ID | names the server a host follows | NTP and strata |
| chronyd and chronyc | chrony's background service, and the command that asks it what it is doing | chrony: the daemon and the command |
| Slew | to run the clock slightly fast or slow until the offset is gone | chrony: the daemon and the command |
| Step | to jump the clock to the right time | chrony: the daemon and the command |
| Coordinated Universal Time (UTC) | the one time the kernel's clock keeps, whatever the zone | The clock and the time zone |
| Time zone | the rules for printing UTC as local time | The clock and the time zone |
| Pool | a group of volunteers' time servers behind shared DNS names | Part 1, The idea |
| Reach register | eight bits that record which of the last eight polls got a reply | Part 1, What happened |
| Skew | how uncertain chronyd's estimate of the clock's frequency is | Part 2, The idea |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check hostnet-config-time
```

## Security lens

- Whoever answers `srv1`'s NTP requests can move its clock, and a wrong clock can make expired certificates look
  valid or break logins. Use servers you run or trust, more than one, and Network Time Security (NTS) where
  the server supports it (`nts` in chrony.conf(5)).
- NTS, standardized in 2020, splits the work in two. A slow, careful step sets up keys, with the same protection
  that secures web sites; after that, each time packet needs only quick arithmetic.
  - The server hands its notes to the client as an encrypted cookie, so it can serve very many clients without
    remembering any of them ([RFC 8915 §1.1](https://www.rfc-editor.org/rfc/rfc8915.html#section-1.1)).
  - NTS proves who answered, but it can't prove how long the answer was held up on the way. An attacker on the path
    can still delay packets, and the standard suggests several sources as a partial remedy
    ([§8.6](https://www.rfc-editor.org/rfc/rfc8915.html#section-8.6)).
- `ns1` answers every client in its `allow` ranges; chronyd serves no clients at all without an `allow` line
  (chrony.conf(5), `allow`). Keep the ranges to your own networks.
- chronyc reaches chronyd over a Unix socket and over UDP port 323 (`cmdport`); `cmdallow` is what would let
  other hosts query it, so leave it out (chrony.conf(5)).
- A large correction shows in the logs: chronyd writes a syslog message whenever it adjusts the clock by more
  than `logchange` (1 second by default), so `journalctl -u chrony` is where a jump is found.

## Further consideration

1. `srv1` has one time source. What does chronyd do when `ns1` becomes unreachable for a day, and how would
   two or three sources change that? Which `chronyc` columns would show you?
2. Why do many organizations keep every server on UTC and leave local time to people's own screens? What
   would you lose by doing that for the Berlin team?

## Reference

- [chrony.conf(5)](https://chrony-project.org/doc/4.6.1/chrony.conf.html): `server`, `pool`, `iburst`, `sourcedir`, `makestep`, driftfile, `local`, `allow`, `nts`, `cmdallow`, `cmdport`, `logchange` (What's real here, Concepts, Part 1, Security lens)
- [chronyc(1)](https://chrony-project.org/doc/4.6.1/chronyc.html): `sources` and its columns, `tracking` and its fields, the Reach register, stratum, root dispersion, `reload sources` (Parts 1, 2)
- [chronyd(8)](https://chrony-project.org/doc/4.6.1/chronyd.html): `-x`, chronyd without control of the clock (What's real here)
- [RFC 5905, NTPv4](https://www.rfc-editor.org/rfc/rfc5905.html): NTP over UDP port 123, strata (Concepts)
- [timedatectl(1)](https://www.freedesktop.org/software/systemd/man/latest/timedatectl.html): `status`, `set-timezone`, `list-timezones` (Part 2)
- [tzfile(5)](https://man7.org/linux/man-pages/man5/tzfile.5.html): the rule files `/etc/localtime` points at (Concepts)
- [Kerberos documentation, krb5.conf](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/krb5_conf.html): `clockskew`, 300 seconds by default (Concepts)
- [RFC 4120, The Kerberos Network Authentication Service (V5)](https://www.rfc-editor.org/rfc/rfc4120.html), §1.6: why hosts need roughly matching clocks (Concepts)
- [RFC 5905, NTPv4](https://www.rfc-editor.org/rfc/rfc5905.html): the reference ID and timing loops (§7.3), the reach register (§9.2, §13.1), stratum, accuracy and avoiding loops (§3) (Concepts, Part 1)
- [RFC 8915, Network Time Security for the Network Time Protocol](https://www.rfc-editor.org/rfc/rfc8915.html): objectives (§1.1), delay attacks (§8.6) (Security lens)
- [chrony project, "Comparison of NTP implementations"](https://chrony-project.org/comparison.html): what chrony does better, by its own account (Concepts)
- [chrony project, "Frequently Asked Questions"](https://chrony-project.org/faq.html): how many servers, when to allow a step, the clock-step limit and security (Concepts, Part 1)
- ["CII Audit Identifies Most Secure NTP Implementation"](https://www.linuxfoundation.org/blog/blog/cii-audit-identifies-secure-ntp-implementation), Linux Foundation, September 28, 2017: Richard Curnow, implemented from scratch (Introduction, Concepts)
- ["Network Time Protocol"](https://en.wikipedia.org/wiki/Network_Time_Protocol), Wikipedia: the first version, RFC 958 (Introduction)
- ["NTP pool"](https://en.wikipedia.org/wiki/NTP_pool), Wikipedia: why the pool began, Adrian von Bidder, January 2003 (Part 1 and its Going deeper)
- ["tz database"](https://en.wikipedia.org/wiki/Tz_database), Wikipedia: Arthur David Olson, Paul Eggert, the naming scheme, ICANN (Concepts)
