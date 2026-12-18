# Audit findings troubleshooting

## Before you start

- `compliance-controls-failed-logins`: the failed-login lockout (AC-7) with `pam_faillock`.
- `compliance-controls-audit-events`: audit records (AU-2) through journald and rsyslog.
- `compliance-controls-boundary`: the boundary firewall (SC-7) with nftables.

## Scenario

Months after srv1's controls were built, in the controls series, the assessor comes back for the yearly retest. srv1 is the server under assessment and fw1 its boundary. The System Security Plan (SSP), the document that says how each control is met, still says what it said: `/etc/ssp/parameters.txt` on srv1 and `/etc/ssp/flows.txt` on fw1.

The assessor reruns the tests from the last assessment, and four findings come back. A **finding** is a test result that doesn't match the plan. Since the last assessment, the change log says only:

- "rsyslog tuning (October)"
- "srv1 rebuilt from the standard image (November)"
- "fw1 rule set changed for an outside contractor (October)"

The four findings, as the assessor wrote them:

1. **Finding 1, Access Control (AC) AC-7:** "Retest of unsuccessful logon attempts: four wrong passwords for `tester`, then the right one: logged in, as the plan expects. The same again: on the second round the right password was refused, and `tester` was locked. The plan says five *consecutive* failures."
2. **Finding 2, Audit and Accountability (AU) AU-2:** "Asked for the records of alice's privileged commands this morning. alice used sudo; `/var/log/auth.log`, the file the log collector reads, has her Secure Shell (SSH) logins but not one sudo record."
3. **Finding 3, AU-8:** "The collector puts srv1's events hours away from fw1's for the same connection. The plan says time stamps in Coordinated Universal Time (UTC), with the offset."
4. **Finding 4, System and Communications Protection (SC) SC-7:** "The outside scan from ext1 found srv1 answering on more than Transmission Control Protocol (TCP) port 80. flows.txt allows only TCP 80 from the Internet."

| Node | Platform | Role | Interface | Address |
|---|---|---|---|---|
| `ext1` | Linux (Debian 13, systemd) | a host on the Internet, where the assessor's outside scan runs | eth1 | `203.0.113.10/24` |
| `fw1` | Linux (Debian 13, systemd) | srv1's boundary firewall (nftables) | eth1, eth2, eth3 | `203.0.113.1/24`, `192.168.2.1/24`, `192.168.3.1/24` |
| `srv1` | Linux (Debian 13, systemd) | the server under assessment: intranet page on TCP 80, admin console on TCP 8080, SSH | eth1 | `192.168.2.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a staff workstation, where the assessor's inside tests run | eth1 | `192.168.3.10/24` |

The accounts and lab passwords are those of the controls series: `alice` (`Lab-alice-1`, in the sudo group), `bob` (`Lab-bob-1`) and `tester` (`Lab-tester-1`).

You may change anything, but you may not close a finding by weakening the control:

- the lockout still locks after five consecutive failures,
- auth.log still gets every authentication event,
- fw1 still denies everything flows.txt doesn't list.

> **What's real here.** Each node is a container on the lab's virtual machine, sharing its kernel. `sshd`, the login library Pluggable Authentication Modules (PAM), journald, rsyslog and nftables are the real Debian 13 programs, so they behave as they would on a real Debian server. A few things differ from a real retest:
>
> - The assessor's tests are scripts in **Tests**. The failed logins are typed by `bad-logins`, the small tool from the controls series.
> - `sshd`'s own protection against repeated failures is turned off for `ws1`, as in the controls series, so you see the per-account lock on its own.
> - The plan is two short text files, not a full document, and `ext1` stands for the whole Internet on `203.0.113.0/24`, a range reserved for documentation (Request for Comments (RFC) 5737).
> - "At boot" means when the node's own services start; a container doesn't boot a kernel of its own.
> - You are both the assessor and the administrator. In a real retest those are different people.

## Concepts for this lab

This lab teaches no new control. It reuses the controls series, and adds a way to work a finding.

<!-- leak-ok: pam_faillock -->

### A finding is a failed test, not a diagnosis

An assessor reports what the test showed and what the plan required; the cause is yours to find. So start where the assessor did: run their test yourself, see the same result, and only then start looking. A finding you can't reproduce isn't understood yet, and a fix you can't test can't be shown to close it.

### Follow the control's chain

A control is never one setting. It is a chain of components that an event passes through, like water through a pipe from the main to the tap. Each component keeps its own evidence of what passed through it.

So walk the chain from the start, and check each link's evidence against what the plan says it should be. The first link whose evidence differs is where to look.

| Control | The chain | Each link's evidence |
|---|---|---|
| AC-7 | sshd → the PAM stacks it calls (auth, then account) → pam_faillock's records | the attempts' results; `faillock --user`; the stacks under `/etc/pam.d/`, read top to bottom; faillock.conf |
| AU-2 | the program → the journal → rsyslog → its rules, in the order it reads them → the file | `journalctl -t PROGRAM`; `systemctl status rsyslog`; `/etc/rsyslog.conf` and every file it includes; the file itself |
| AU-8 | the system's clock and zone → each program that writes a time stamp | `date`; `timedatectl`, or `/etc/localtime` and `/etc/timezone`; the time stamps in each log |
| SC-7 | a packet → fw1's chains, rule by rule → srv1 | the scan's results; `nft list ruleset` with its counters, before and after the scan; flows.txt; `/etc/nftables.conf` |

```mermaid
flowchart LR
  F[finding] --> R[run the assessor's test: same result?]
  R --> C{next link in the chain: does its evidence match the plan?}
  C -->|yes| C
  C -->|no| D[that link: read its configuration as the program reads it]
  D --> X[change one thing, retest]
```

<details class="deeper"><summary>Going deeper: the evidence commands, option by option</summary>

| Command | What it shows |
|---|---|
| `faillock --user tester` | the failure records `pam_faillock` holds for that account: one line per failure, with its time and source |
| `journalctl -t sudo -n 2 --no-pager -o short-iso` | the journal's newest 2 entries (`-n 2`) from the program that tags itself `sudo` (`-t`), printed straight out (`--no-pager`) with full date and time (`-o short-iso`) |
| `systemctl status rsyslog` | whether the service is running, since when, and its latest messages |
| `date -Iseconds` | the current time in the form of the International Organization for Standardization (ISO) standard 8601, to the second, with the offset from UTC at the end (`+00:00` for UTC itself) |
| `timedatectl` | the system's clock, its time zone, and whether the clock is synchronised |
| `nft list ruleset` | every table, chain and rule nftables is running now, with each `counter`'s packets and bytes |

The **Tests** run some of these for you: **tester's failure records on srv1** is `faillock --user tester`, and **fw1's rules and counters** is `nft list ruleset`. **A sudo event on srv1, in the journal and in auth.log** runs one sudo command as alice, then prints the newest sudo records from each place, under the headings `--- journal` and `--- auth.log`.

</details>

### Read configuration as the program reads it

A program reads its configuration in a fixed order, and the first match often wins. A line that looks harmless on its own can change everything below it:

- PAM runs a stack's lines top to bottom, and a line can make it jump ahead.
- rsyslog reads its main file and the files it includes, in order, and a rule can stop a message from going any further.
- nftables runs a chain's rules in order until one decides what happens to the packet.

So read the whole configuration, every included file, in the order the program reads it.

### When does a change take effect?

Some programs read a setting each time they use it; others only when they start. A fix to the second kind does nothing until the program restarts.

A fix made only to a running state, such as a rule loaded by hand, has a different problem. It is lost at the next boot, unless the file the program loads at boot changes too. A retest after a restart, or a reboot, proves both.

### One change at a time, and evidence at the end

Change one thing, rerun the test, and note the result. If it didn't help, undo it before the next idea; otherwise you won't know which change did what. When the test passes, keep its output with the date. Closing a finding needs the same kind of evidence the finding came from.

## Part 1 — Finding 1: the lockout comes too early

```show
title: "Two rounds of the AC-7 retest"
text: "Step through the assessor's retest, and what pam_faillock should hold after each step."
simplifies: "The attempts run from ws1 over SSH; each line is one login."
simulate:
  - caption: "Round one: four wrong passwords for tester. pam_faillock should hold four failures."
    send: [{path: [ws1, fw1, srv1], label: "4 × wrong", color: "#c92a2a"}]
  - caption: "Then the right password: logged in. Read faillock --user tester now, and compare what it holds with what the plan expects."
    send: [{path: [ws1, fw1, srv1], label: "right password", color: "#2b8a3e"}]
  - caption: "Round two: four more wrong passwords, then the right one, refused. How many failures did pam_faillock count?"
    send: [{path: [ws1, fw1, srv1], label: "4 × wrong, then right", color: "#c92a2a", drop: "refused: locked"}]
  - caption: "The goal: both rounds end with tester logged in, and five wrong passwords in a row still lock the account. That retest, saved with its date, closes the finding."
```

Run **The assessor's AC-7 retest** in **Tests**, with **tester's failure records on srv1** after each round (and **Unlock tester on srv1** between your tries).

**Predict.** If successful logins worked as the plan expects, how many failure records would `faillock --user tester` show just before the second right password?

**Task 1.** Make srv1 lock `tester` only after five consecutive failures, as the plan says, with the lockout still working.

## Part 2 — Finding 2: sudo's records are missing

```show
title: "Where does a sudo record stop?"
text: "Step through one sudo event on its way from sudo to auth.log, inside srv1."
simplifies: "The components inside srv1 are drawn as boxes; the log collector that reads auth.log is not drawn."
stage:
  nodes:
    sudo: {at: [40, 200], kind: host, label: "sudo"}
    journal: {at: [250, 200], kind: server, label: "journald"}
    rsyslog: {at: [460, 200], kind: server, label: "rsyslog · its rules"}
    authlog: {at: [670, 200], kind: server, label: "/var/log/auth.log"}
  links:
    - sudo-journal
    - journal-rsyslog
    - rsyslog-authlog
simulate:
  - caption: "alice runs a command with sudo, and sudo logs it through the system logger. Does the journal have it?"
    send: [{from: sudo, to: journal, label: "sudo record", color: "#1c7ed6"}]
  - caption: "journald forwards it to rsyslog. Is rsyslog running, and does it receive it?"
    send: [{from: journal, to: rsyslog, label: "forwarded", color: "#1c7ed6"}]
  - caption: "rsyslog's rules, in the order it reads them, decide which file gets the message. sshd's messages arrive in auth.log; sudo's don't. What differs?"
    send: [{from: rsyslog, to: authlog, label: "auth.log?", color: "#868e96", drop: "missing"}]
  - caption: "The goal: the same test shows the sudo record in both the journal and auth.log, and sshd's records still arrive there too."
```

Run **A sudo event on srv1, in the journal and in auth.log**, and compare the two halves of its output.

**Predict.** If the journal has the sudo record and auth.log doesn't, which link of the chain do you read next, and in what order?

**Task 2.** Make sudo's records reach `/var/log/auth.log` again, without losing any other authentication event.

## Part 3 — Finding 3: time stamps hours apart

```show
title: "The same moment, two time stamps"
text: "Step through one connection logged on fw1 and on srv1."
simplifies: "Clocks are drawn in sync; the lab's nodes share the host's clock."
simulate:
  - caption: "ws1 logs in to srv1 through fw1. fw1's logs stamp the moment with its offset."
    send: [{path: [ws1, fw1, srv1], label: "SSH login", color: "#2b8a3e"}]
  - caption: "srv1 stamps the same moment with its own offset. Same instant, different numbers: which offset does the plan require?"
    send: [{from: srv1, to: fw1, label: "time stamp offset?", color: "#868e96"}]
  - caption: "The goal: srv1's clock and the lines in its auth.log both carry the offset the plan requires, so the collector lines up the two systems' events."
```

Run **The time on srv1**, and compare with `date -Iseconds` on fw1 and the ends of each auth.log's time stamps.

**Predict.** After you correct the setting, will the next line rsyslog writes to auth.log carry the new offset straight away?

**Task 3.** Make srv1 stamp its records in UTC, as AU-8 in the plan says, in the system and in auth.log.

## Part 4 — Finding 4: more open than the plan

```show
title: "The outside scan, rule by rule"
text: "Step through ext1's probes as fw1's forward chain sees them."
simplifies: "Only the first packet of each probe is drawn."
simulate:
  - caption: "ext1's probe of TCP 80 is allowed: flows.txt lists it."
    send: [{path: [ext1, fw1, srv1], label: "tcp/80", color: "#2b8a3e"}]
  - caption: "The probes of TCP 22 and 8080 should meet nothing that accepts them and reach the drop counter. The scan says they reached srv1."
    send: [{path: [ext1, fw1, srv1], label: "tcp/22, tcp/8080", color: "#c92a2a"}]
  - caption: "Which rule accepted them? fw1's counters, read before and after one scan, answer it."
  - caption: "The goal: from ext1 only TCP 80 answers, staff still reach srv1, and fw1 loads the same rules after a restart."
```

Run **fw1's rules and counters**, then **Reach srv1 from the Internet**, then the rules again.

**Predict.** If the probes of TCP 22 and 8080 had reached the final counter, what would the scan have shown instead?

**Task 4.** Make srv1 reachable from the Internet on TCP 80 only, as flows.txt says, in the rules fw1 runs now and in the ones it loads at boot, with the staff flows unchanged.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check compliance-troubleshooting
```

## Further consideration

1. Each finding came from a change that someone made for a reason. Which check, run right after each change, would have caught it before the assessor did?
2. Findings 2 and 3 were both found by people reading logs. How would you monitor that a control keeps working, so a missing record or a wrong offset raises an alert the day it starts?
3. For each finding, write the one-line evidence you'd give the assessor to close it: the test, its result, and the date.

## Reference

- [NIST SP 800-53 Rev. 5, Release 5.2.0](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final): AC-7, AU-2, AU-8 and SC-7, as in the controls series.
- [pam_faillock(8) and faillock.conf(5)](https://man7.org/linux/man-pages/man8/pam_faillock.8.html): the module, its options and the records it keeps.
- [pam.conf(5)](https://man7.org/linux/man-pages/man5/pam.conf.5.html): stacks, control values and jumps.
- [rsyslog documentation: filter conditions](https://www.rsyslog.com/doc/configuration/filters.html) and [RainerScript control structures](https://www.rsyslog.com/doc/rainerscript/control_structures.html): how rules select messages, and the order they run in.
- [timedatectl(1)](https://www.freedesktop.org/software/systemd/man/latest/timedatectl.html) and [localtime(5)](https://www.freedesktop.org/software/systemd/man/latest/localtime.html): the system time zone.
- [journalctl(1)](https://www.freedesktop.org/software/systemd/man/latest/journalctl.html) and [systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html): `-t`, `-n`, `--no-pager`, `-o short-iso`; `status`.
- [date(1), GNU coreutils](https://www.gnu.org/software/coreutils/manual/html_node/date-invocation.html): `-I`/`--iso-8601=seconds`.
- [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737): `203.0.113.0/24`, reserved for documentation.
- [nftables wiki: Quick reference](https://wiki.nftables.org/wiki-nftables/index.php/Quick_reference-nftables_in_10_minutes): rule order, counters and loading a rule set from a file.
