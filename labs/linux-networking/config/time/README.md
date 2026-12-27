# Time: chrony as a client, and timedatectl

## Before you start

- `services-reading-network-time`: the Network Time Protocol's messages, strata and the arithmetic of offset and delay.
- `hostnet-config-name-resolution`: `ns1`'s name, which `srv1` can resolve now.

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
>   public time server. `ns1` has no upstream server either: it serves its own clock and gives itself a stratum
>   with its `local stratum` line (chrony.conf(5)). The lab picks that stratum when it starts, somewhere from 4
>   to 11, so the number you read in Task 2 is your own; in the run shown in this workbook it was 10. A real
>   site's time server would itself follow better sources, such as public servers or a satellite receiver.
> - **One clock for every node.** All lab nodes are containers on one virtual machine. Containers share its kernel,
>   and therefore its clock. A chrony allowed to steer that clock would steer it for every lab at once. So
>   chronyd runs here with `-x`: "This option disables the control of the system clock. chronyd will not try to
>   make any adjustments of the clock" (chronyd(8)). It still asks its server, measures the offset and reports
>   it, which is everything this lab looks at. On a real server, drop the `-x`.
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

### NTP and strata

The **Network Time Protocol (NTP)** keeps a clock right by asking a server for its time. The question and answer
travel over the User Datagram Protocol (UDP), port 123. The client allows for how long the answer took to arrive,
so a slow network doesn't make the clock wrong (the NTP standard, Request for Comments (RFC) 5905). The primer
works through that arithmetic.

Servers form layers called **strata**, like a family tree of who learned the time from whom. A server with a
reference clock attached (a satellite receiver, an atomic clock) is stratum 1. A server that follows it is
stratum 2, and so on (chronyc(1), `tracking`). A client takes the stratum of its server plus one.

### chrony: the daemon and the command

**chrony** is the NTP implementation Debian and Red Hat Enterprise Linux ship. It has two halves:

- `chronyd` is the daemon, the background service that talks to servers and looks after the clock.
- `chronyc` is the command you type to ask the daemon what it is doing.

In normal operation `chronyd` never jumps the clock. It **slews** it instead: runs it slightly fast or slow until
the offset is gone, so time never goes backwards for programs. Debian's file has `makestep 1 3`, which lets it
**step** (jump) the clock, but only in its first three updates and only for an offset over one second. That is
for a server that boots with a badly wrong clock (chrony.conf(5), `makestep`).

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

## Part 1 — chrony, pointed at the site's server

### The idea

Debian's `chrony.conf` names `2.debian.pool.ntp.org` and reads more sources from `/etc/chrony/sources.d/`. You
make two changes:

1. Comment out the pool line, so chronyd stops trying the Internet.
2. Add `ns1` in a file of its own in `sources.d/`.

That way the package's own file needs only one small change. Then you start chronyd and watch it pick its source.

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

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check hostnet-config-time
```

## Security lens

- Whoever answers `srv1`'s NTP requests can move its clock, and a wrong clock can make expired certificates look
  valid or break logins. Use servers you run or trust, more than one, and Network Time Security (NTS) where
  the server supports it (`nts` in chrony.conf(5)).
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

- [chrony.conf(5)](https://chrony-project.org/doc/4.6.1/chrony.conf.html): `server`, `pool`, `iburst`, `sourcedir`, `makestep`, `local`, `allow`, `nts`, `cmdallow`, `cmdport`, `logchange` (What's real here, Concepts, Part 1, Security lens)
- [chronyc(1)](https://chrony-project.org/doc/4.6.1/chronyc.html): `sources` and its columns, `tracking` and its fields, the Reach register, stratum, root dispersion, `reload sources` (Parts 1, 2)
- [chronyd(8)](https://chrony-project.org/doc/4.6.1/chronyd.html): `-x`, chronyd without control of the clock (What's real here)
- [RFC 5905, NTPv4](https://www.rfc-editor.org/rfc/rfc5905): NTP over UDP port 123, strata (Concepts)
- [timedatectl(1)](https://www.freedesktop.org/software/systemd/man/latest/timedatectl.html): `status`, `set-timezone`, `list-timezones` (Part 2)
- [tzfile(5)](https://man7.org/linux/man-pages/man5/tzfile.5.html): the rule files `/etc/localtime` points at (Concepts)
- [Kerberos documentation, krb5.conf](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/krb5_conf.html): `clockskew`, 300 seconds by default (Concepts)
