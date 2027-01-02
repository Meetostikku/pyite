# A network device baseline: write the checklist, then hold two routers to it

## Introduction

**What this lab is about.** Lesson `baseline-primer` tells how the Security Content Automation Protocol (SCAP) came about, and the scan series used it to hold one server to its baseline. Routers have no such scanner profile here, yet they need a baseline just as much. This lab writes one by hand, from the controls, and checks two routers against it from outside.

**The problem: two planes, managing the router and what it forwards.** A router does two separate jobs. It forwards other people's traffic, and it lets its own administrators in to manage it. Security guides treat the two separately.

Think of a bank branch. The cash desk serves customers all day. The back office, where staff change the safe's code, is a different door with different rules. For a router, the back office is the **management plane**: how people and tools reach the device, who they are, what is logged, and what time it says. The cash desk is the **data plane**: the traffic the router forwards for everyone else.

This lab is about the management plane. That's where a stolen password turns into control of the network.

**Where it came from.** The management protocols on a router have their own histories, and two matter here. Secure Shell (SSH), the encrypted login, has its origin story in lab `baseline-scan-fix-by-hand`. The Simple Network Management Protocol (SNMP) went years without real security; a fold in "Concepts for this lab" tells why.

**Where this lab fits.** This lab follows the six labs of the scan series in the module "Hardening to a baseline in practice", which end with `baseline-scan-drift`. It swaps the one server for two routers, one running Nokia SR Linux and one running FRR on Linux. The module then ends with `baseline-troubleshooting`, back on the server.

## Before you start

- `baseline-primer`: what a baseline is, and how a scanner checks one on a server.
- `compliance-reading-stigs` (35-cyber-compliance): what a Security Technical Implementation Guide (STIG) is, and how its rules point back to controls.
- `services-device-management` and `services-logging-snmp` (04-ip-services): the SR Linux commands for banners, logging, time and the Simple Network Management Protocol (SNMP), and how a change waits in a candidate configuration until you commit it. This lab reuses them without teaching them again.
- Linux basics for the second router: editing a service's configuration file, listing processes, and a short shell script.

## Scenario

The servers in this module have a scanner. `oscap` reads the rules of the SCAP Security Guide (SSG) and checks them one by one (`baseline-primer`). The routers have nothing like that: there is no SSG profile for a Nokia SR Linux router or for FRR. The auditor still wants to see that they are hardened.

So you'll do what network teams do:

1. Write a short baseline of your own, built from the controls.
2. Check both routers against it from the management server.
3. Fix what fails.
4. Turn the checklist into a script. Its output is the evidence you hand the auditor.

`r1` runs SR Linux. `r2` runs FRR on Alpine Linux. Both were set up quickly and never reviewed.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `noc` | Linux (Debian) | management server: syslog receiver, Network Time Protocol (NTP) server, SNMP tools, Secure Shell (SSH) client | `eth1` `192.168.2.10/24`, `eth2` `192.168.3.10/24` |
| `r1` | Nokia SR Linux | router | `e1-1` `192.168.2.1/24`, `e1-2` `10.0.12.0/31` (spare) |
| `r2` | FRR on Alpine Linux | router | `eth1` `192.168.3.1/24`, `eth2` `10.0.12.1/31` (spare) |

You work on `noc`, logged in as `root`. `ssh r1` and `ssh r2` log you in to the routers as `alex`, with a key the lab has already installed.

### What's real here, and what isn't

Both routers are containers on the lab's virtual machine (VM), like every node in PYITE.

- **`r1` stands in for a vendor router.** SR Linux is Nokia's network operating system (NOS), here run as a container. Its configuration tree, its commands and its factory defaults are SR Linux's own, so what you find and fix on `r1` is what you would find and fix in SR Linux. What it doesn't have is the hardware: no console port, no power supplies, no boot image to verify.
- **`r2` stands in for a router built on a general-purpose Linux.** FRR is a routing suite: it does the routing, and the operating system does the rest. Alpine Linux supplies the management services (`sshd`, `snmpd`, `chronyd`, BusyBox `syslogd`). One thing a container can't do: set the clock, because it shares the clock of the VM. So `r2`'s time service follows `noc` without setting the clock (Part 3).
- **The baseline is yours, not the Defense Information Systems Agency's (DISA's).** A production audit of a Cisco, Juniper or Nokia router uses that vendor's Network Device Management (NDM) STIG.
  - It has its own rule IDs, exact check text and a severity for every rule.
  - It also has many more rules than your six items: the NDM STIG for routers running Cisco's Internetwork Operating System, IOS XR, lists 27 on stigviewer.com.
  - Your checklist covers the same families in a shorter form. A fold in Part 1 shows two real rules that ask for more than this lab does.
- **The secrets are on the page.** The SNMP passwords below are lab values printed in this workbook. On a real network they come from a secrets store, and logins come from named accounts on a central authentication server.

## Concepts for this lab

### The guides that cover it

The DISA splits its guidance for a router in two:

- The **Network Device Management Security Requirements Guide** (the NDM SRG) states the management requirements for any network device. Each vendor's **NDM STIG** turns them into rules for one product.
- Separate router and switch guides cover the data plane.

Most management requirements fall into six families. Each one maps to a control in Special Publication (SP) 800-53 of the National Institute of Standards and Technology (NIST). A control says what must be achieved, never which command achieves it.

| Family | Asks for | NIST SP 800-53 |
|---|---|---|
| encrypted, authenticated management | SSH only, no Telnet; named accounts; keys or a central server, no shared passwords | AC-17(2), IA-2 |
| login notice | the approved notice before anyone logs in | AC-8 |
| central logging | logs leave the device for a server that keeps them | AU-4(1), AU-9(2) |
| time | the device's clock from an authoritative source, so logs from many devices line up | AU-8, SC-45(1) |
| monitoring | SNMP version 3 (SNMPv3) with authentication and privacy; no community strings | SC-8, IA-3 |
| least functionality | unused interfaces and services off | CM-7 |

Two of those words need a picture. Older SNMP (versions 1 and 2c) has no real login. A request carries a **community string**, a shared word sent in clear text, and the agent answers anyone who knows the word. SNMPv3 replaces it with named users. Each user has an authentication password, which proves who is asking, and a privacy password, which encrypts the reply (Request for Comments (RFC) 3414).

The gap was known. The first SNMP framework defined only the trivial community-string scheme, a known fundamental weakness, and real security was left for later ([RFC 3410 §3.4 and §5](https://www.rfc-editor.org/rfc/rfc3410.html#section-3.4)); The fold below tells why. Version 2c's community strings are the older design that your checklist turns off.

<details class="deeper"><summary>Going deeper: why SNMP went so long without security</summary>

The Internet Engineering Task Force's (IETF's) own overview of SNMPv3 explains why SNMP shipped without real security for so long. The first SNMP framework expected several authentication schemes but defined only the trivial community-string one. That was a known fundamental weakness, left because commercial-grade security was thought likely to be contentious to design and hard to get approved, since "security" means different things to different people.

Later, of the competing designs for SNMPv2, the community-based SNMPv2c had the most support but no security, while the versions that had security lacked consensus. SNMPv3, documented in December 2002, filled the block that had been left for "later" ([RFC 3410 §3.4 and §5](https://www.rfc-editor.org/rfc/rfc3410.html#section-3.4)).

</details>

The other families have reasons of their own, and the protocols' own documents state them.

- **Encrypted management.** SSH was designed in 1995 to replace Telnet, rlogin and similar protocols, which offered neither strong authentication nor confidentiality ([Wikipedia, SSH](https://en.wikipedia.org/wiki/SSH), "Historical development").
- **Central logging.** Syslog's standard warns that over an unreliable transport such as the User Datagram Protocol (UDP), messages may be lost, may be intercepted and discarded or changed by an attacker to hide what they did, and travel unencrypted ([RFC 5424 §8.5, §8.7 and §8.8](https://www.rfc-editor.org/rfc/rfc5424.html#section-8.5)). NIST gives the matching reason for keeping logs on another system, AU-9(2): to protect the records' confidentiality and integrity ([NIST SP 800-53 Rev. 5, AU-4(1)](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final), guidance).
- **Time.** The guidance for SC-45(1) puts it in one line: synchronizing clocks with an authoritative source gives uniform time stamps across systems connected over a network ([NIST SP 800-53 Rev. 5, SC-45(1)](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final)). Without it, two routers' logs of the same event can't be put in order.
- **Least functionality.** CM-7's guidance notes that some functions and services a product provides by default may not be needed, and that unused ports and protocols should be disabled to prevent unauthorized connections ([NIST SP 800-53 Rev. 5, CM-7](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final)).

DISA's documents are the authority for the exact wording and the requirement IDs. Lesson `compliance-reading-stigs` explains how to read them. Your checklist in this lab names only the controls.

### A checklist you can check from outside

A good checklist item has three parts:

1. **What** must be true.
2. **Which control** asks for it.
3. **How to check it** without trusting the device's own word.

The third part is the one people skip. Take "SNMPv3 only". You could read the SNMP configuration and look for community lines. A stronger check is the one an attacker would make: send a request with the community `public` and see that nothing answers. The outside test also catches settings you didn't know existed, and an auditor can repeat it from the management server.

### Two kinds of router

The checklist is the same for both routers. The fixes are not.

- `r1` is a network operating system. Every management service is set in one configuration tree, with commands like `set / system ntp …`.
- `r2` is a routing suite on a general-purpose Linux. FRR handles routing and its own interface settings. The management services are ordinary Linux daemons (`sshd`, `snmpd`, `chronyd` and BusyBox `syslogd`), each with its own file.

## Part 1 — Write the checklist

### Why

You can't check against a baseline nobody wrote down. Writing it yourself, with a control on every line, also makes it defensible. Every item is there because a control asks for it, not because someone likes it.

### How

Start from the six families above. For each one, write one line with three things: the requirement in your words, its control in brackets, and the command that shows it from `noc`. For example:

```text
2. A login banner with the approved notice before every login (AC-8): ssh shows "Authorized use only"
```

The approved notice for these routers is short: `Authorized use only. Activity on this device is monitored and recorded.`

```show
title: "From a control to a checklist line"
text: "Step through how one line of the checklist is built. Each arrow means 'feeds into'."
simplifies: "One item is shown; the checklist has six, one per family."
stage:
  nodes:
    ctl: {at: [60, 140], icon: "🏛", label: "AC-8"}
    req: {at: [260, 40], icon: "📝", label: "requirement"}
    how: {at: [260, 240], icon: "🔍", label: "check from noc"}
    line: {at: [470, 140], icon: "✅", label: "checklist line"}
  links:
    - ctl-req
    - ctl-how
    - req-line
    - how-line
tables:
  "checklist line 2":
    columns: [requirement, control, "check from noc"]
    rows: []
simulate:
  - caption: "Start from the control. AC-8, system use notification, says: show a notice before access is granted. It doesn't say how; that is your job."
    send: [{from: ctl, to: req, label: "what", color: "#1c7ed6"}]
    tables: {"checklist line 2": {set: [["approved notice before every login", "", ""]]}}
  - caption: "Then decide how you would prove it without trusting the router: log in from noc and read what appears before the prompt."
    send: [{from: ctl, to: how, label: "how", color: "#1c7ed6"}]
    tables: {"checklist line 2": {set: [["approved notice before every login", "AC-8", "ssh shows \"Authorized use only\""]]}}
  - caption: "Together they make one line that anyone can repeat. Five more lines like it, one per family, make the checklist for Task 1."
    send: [{from: req, to: line, label: "", color: "#2b8a3e"}, {from: how, to: line, label: "", color: "#2b8a3e", at: 0.3}]
```

**Task 1.** Write `/root/checklist.txt` on `noc`: at least six items, one per line, each naming its NIST SP 800-53 control (like `AC-8`), and together covering SSH, the banner, logging, NTP, SNMP and interfaces.

### What happened

A complete list has the six families, each with a control and a check from `noc`. The lab's check reads your file for six lines that name a control, and for the six subjects.

Now look at what isn't on it: routing protocol security, access lists for transit traffic, and the hardware. Those belong to the router guides, not the management one. A short list that every router really meets is worth more than a long one nobody checks.

<details class="deeper"><summary>Going deeper: two real NDM STIG rules that ask for more</summary>

A vendor's NDM STIG is stricter than your six lines. Two rules from DISA's Cisco IOS XR Router NDM STIG, as stigviewer.com shows them (release of 26 February 2026):

| Vulnerability ID | STIG ID | Severity | Title |
|---|---|---|---|
| `V-216547` | `CISC-ND-001450` | high | The Cisco router must be configured to send log data to at least two syslog servers for the purpose of forwarding alerts to the administrators and the information system security officer (ISSO). |
| `V-216535` | `CISC-ND-001030` | medium | The Cisco router must be configured to synchronize its clock with the primary and secondary time sources using redundant authoritative time sources. |

The check for each one is to read the router's configuration for two servers. For the time rule it ends: "If the Cisco router is not configured to synchronize its clock with redundant authoritative time sources, this is a finding." This lab's routers each have one log server and one time source, `noc`. Your checklist would pass them; that STIG would not. When you adapt a real STIG, its rules set the number, not your checklist.

</details>

```quiz
question: "Why does every checklist line name a control?"
choices:
  - text: "So each item can be traced to a requirement, and nobody has to argue whether it belongs"
    correct: true
    why: "The control is the reason for the item; without it, the checklist is one engineer's opinion."
  - text: "Because the scanner needs the control id to run the check"
    why: "There is no scanner here; the control is for people."
  - text: "Because NIST controls are the commands to run"
    why: "Controls say what must be achieved, never how; the check column is yours."
```

## Part 2 — Hold r1 to it

### Why

SR Linux keeps everything in one tree. That makes it easy to read the whole management configuration at once. It also makes it easy to miss what the factory set for you, because a setting you never typed looks just like one you did.

### How

Look first, before you change anything.

**Predict.** You have never configured SNMP on `r1`. If you send it a request with the community `public`, what do you expect?

Run **SNMP get with the community public, to both routers** in the **Tests** panel. It sends this request to each router:

```text
snmpget -v2c -c public -t 1 -r 0 192.168.2.1 sysName.0
```

| Part | Meaning |
|---|---|
| `snmpget` | ask an SNMP agent for one value |
| `-v2c` | use SNMP version 2c |
| `-c public` | the community string to send |
| `-t 1 -r 0` | wait 1 second for an answer, and don't retry |
| `192.168.2.1` | the router to ask (`r1`) |
| `sysName.0` | the value to ask for: the device's name |

Then read the router's management configuration from `noc`:

(`-n` stops `ssh` from reading the rest of the block as its input.)

```bash on:noc
ssh -n r1 "info from running /system banner"
ssh -n r1 "info from running /system snmp"
ssh -n r1 "info from state /system ntp"
ssh -n r1 "info from running /interface ethernet-1/2 admin-state"
tail -3 /var/log/remote.log
```

Each `ssh r1 "…"` line runs one SR Linux command on `r1` and prints the answer on `noc`.

- `info` prints a part of the configuration tree.
- `from running` reads the **running** configuration: what has been committed.
- `from state` reads the **state**: the configuration plus live values, such as whether NTP is synchronized.
- The path (`/system banner`, `/system snmp`, …) picks the branch of the tree.
- `tail -3 /var/log/remote.log` shows the last three lines that `noc`'s syslog receiver has written.

The SNMP test, measured before any change, answered for both routers:

```text
SNMPv2-MIB::sysName.0 = STRING: r1
```

Read it from the left. `SNMPv2-MIB::sysName.0` is the value you asked for, by its name in the Management Information Base (MIB). `STRING: r1` is its type and its value. `r2` answered too.

You never configured `public` on `r1`, yet it answered. SR Linux ships an access group, `SNMPv2-RO-Community`, with that community (lab `services-logging-snmp` met it first), and the SNMP agent is on in the `default` network instance. The rest of the look told the same story:

- `r1` already shows a banner, SR Linux's own welcome box. It isn't the approved notice.
- Nothing from `r1` was in `remote.log`.
- NTP was off.
- The spare port was up.

So five of the six items fail. Only SSH with `alex`'s key passes, because the lab set that up.

The SR Linux commands you need, from labs `services-device-management` and `services-logging-snmp`:

```text
set / system banner login-banner "…"
set / system logging network-instance default
set / system logging remote-server 192.168.2.10 transport udp
set / system logging remote-server 192.168.2.10 facility auth priority match-above informational
set / system ntp admin-state enable
set / system ntp network-instance default
set / system ntp server 192.168.2.10 iburst true
set / system snmp access-group lab-v3 security-level auth-priv
delete / system snmp access-group SNMPv2-RO-Community
set / interface ethernet-1/2 admin-state disable
```

| Line | What it does |
|---|---|
| `banner login-banner "…"` | the text shown at login; put the approved notice between the quotes |
| `logging network-instance default` | send log messages out through the `default` network instance, where `noc` is reachable |
| `logging remote-server 192.168.2.10 transport udp` | send them to `noc` over the User Datagram Protocol (UDP), the usual syslog transport |
| `… facility auth priority match-above informational` | which messages to send: those of the `auth` facility at `informational` or more severe |
| `ntp admin-state enable`, `ntp network-instance default` | turn the NTP client on, and reach the server through `default` |
| `ntp server 192.168.2.10 iburst true` | use `noc` as the time source; `iburst` sends a quick burst of requests at the start, so the first sync comes sooner |
| `snmp access-group lab-v3 security-level auth-priv` | an access group that only accepts SNMPv3 requests with both authentication and privacy |
| `delete … SNMPv2-RO-Community` | remove the factory group that answers `public` |
| `interface ethernet-1/2 admin-state disable` | turn the spare port off |

The SNMPv3 user is `mon`, with `hmac-sha2-256` authentication password `mon-auth-pass` and `cfb128-aes-128` privacy password `mon-priv-pass`. `hmac-sha2-256` is the authentication algorithm, a Hash-based Message Authentication Code (HMAC) with SHA-256. `cfb128-aes-128` is the encryption: the Advanced Encryption Standard (AES) with a 128-bit key.

To test the user from `noc`, the lab's own check sends this SNMPv3 request:

```text
snmpget -v3 -l authPriv -u mon -a SHA-256 -A mon-auth-pass -x AES -X mon-priv-pass -t 2 -r 1 192.168.2.1 sysName.0
```

| Option | Meaning |
|---|---|
| `-v3` | SNMP version 3 |
| `-l authPriv` | security level: authenticate and encrypt |
| `-u mon` | the user name |
| `-a SHA-256`, `-A mon-auth-pass` | the authentication algorithm and password |
| `-x AES`, `-X mon-priv-pass` | the privacy (encryption) algorithm and password |
| `-t 2 -r 1` | wait 2 seconds, and retry once |

```show
title: "r1's management plane, before and after"
text: "Step through the six checklist items on r1. 'before' was measured before Task 2, 'after' once the changes are committed."
simplifies: "Each item is one or two lines of SR Linux configuration; the real changes go in together, in one commit."
scene: {type: table, from: "baseline-network-devices, SR Linux r1, checks from noc (snmpget, ssh, remote.log)"}
tables:
  "r1 against the checklist":
    columns: [item, before, after, "the evidence after"]
    rows:
      - ["1 SSH, keys", PASS, "", ""]
      - ["2 notice", FAIL, "", ""]
      - ["3 logging", FAIL, "", ""]
      - ["4 NTP", FAIL, "", ""]
      - ["5 SNMPv3 only", FAIL, "", ""]
      - ["6 spare port", FAIL, "", ""]
simulate:
  - caption: "Before: SSH with alex's key works, because the lab set it up. The other five fail: a factory welcome box, no logs on noc, NTP off, public answered, the spare port up."
    mark: {"r1 against the checklist": {"1 SSH, keys": {before: ok}, "2 notice": {before: bad}, "3 logging": {before: bad}, "4 NTP": {before: bad}, "5 SNMPv3 only": {before: bad}, "6 spare port": {before: bad}}}
  - caption: "After the commit, the approved notice is the login banner: ssh r1 prints it before every login."
    tables: {"r1 against the checklist": {set: [["1 SSH, keys", PASS, PASS, "ssh alex with a key"], ["2 notice", FAIL, PASS, "notice before login"]]}}
  - caption: "Logging and NTP point at noc. Lines from 192.168.2.1 fill remote.log, and NTP says synchronized after about half a minute."
    tables: {"r1 against the checklist": {set: [["3 logging", FAIL, PASS, "from 192.168.2.1: <182>1 …"], ["4 NTP", FAIL, PASS, "synchronized 192.168.2.10"]]}}
  - caption: "With the factory access group deleted, a request with the shared password public (an SNMPv2c community) gets no answer at all. The user mon, with its own password and encryption (SNMPv3), gets one."
    tables: {"r1 against the checklist": {set: [["5 SNMPv3 only", FAIL, PASS, "v2c: Timeout; v3: STRING: r1"]]}}
  - caption: "The spare port is administratively down. Five items went from FAIL to PASS in one commit, and all six pass. Part 3 does the same on r2, where the fixes live elsewhere."
    tables: {"r1 against the checklist": {set: [["6 spare port", FAIL, PASS, "admin-state disable"]]}}
    mark: {"r1 against the checklist": {"1 SSH, keys": {after: ok}, "2 notice": {after: ok}, "3 logging": {after: ok}, "4 NTP": {after: ok}, "5 SNMPv3 only": {after: ok}, "6 spare port": {after: ok}}}
```

**Task 2.** Bring `r1` up to your checklist: the approved notice as its login banner, logs to `noc`, time from `noc`, SNMPv3 with the `mon` user only, and `ethernet-1/2` administratively down. Log in on `r1` from its terminal, or with `ssh r1` from `noc`. Make the changes between `enter candidate` and `commit now`, so they take effect together.

### What happened

Measured on the lab after the commit:

- `ssh r1` prints the notice before every login and every command.
- `remote.log` on `noc` fills with lines like `from 192.168.2.1: <182>1 … r1 sr_log_mgr …`. `from 192.168.2.1` is the sender, `r1`. `sr_log_mgr` is the SR Linux process that wrote the line.
- `info from state /system ntp synchronized` says `unsynchronized` for the first half a minute, then `synchronized 192.168.2.10`.
- `snmpget -v2c -c public` now ends with `Timeout: No Response from 192.168.2.1.` The router no longer answers the community at all.
- The SNMPv3 request returns `STRING: r1`.

<details class="deeper"><summary>Going deeper: the number in angle brackets</summary>

Every syslog message starts with a priority value (PRI) in angle brackets. It packs two numbers into one: facility × 8 + severity (RFC 5424 §6.2.1). The facility says which part of the system wrote the message; the severity says how urgent it is, from 0 (emergency) to 7 (debug).

`<182>` is 22 × 8 + 6: facility 22 (`local6`, one of the facilities left for local use) and severity 6 (informational). The `1` straight after it is the version of the RFC 5424 message format. `r2`'s lines in Part 3 use the older format, without a version.

</details>

While you're in the tree, look at `info from running /system aaa authentication`. Besides `alex`, it holds platform accounts (`admin-user`, `linuxadmin-user`) with keys and a password of their own. An account you didn't create is still an account on your device. Reviewing it belongs on the checklist too.

```quiz
question: "You never set SNMP community public on r1, but it answered. What does that say about building a baseline?"
choices:
  - text: "Factory defaults are part of the configuration; check what the device does, not only what you typed"
    correct: true
    why: "SR Linux ships SNMPv2-RO-Community; an outside check found it, a review of your own commands wouldn't."
  - text: "SR Linux has a bug"
    why: "It's a documented default; the lesson is to look."
  - text: "Read-only SNMP doesn't matter"
    why: "Read-only SNMP gives away interfaces, addresses and neighbors, which is a map for an attacker."
```

## Part 3 — Hold r2 to it

### Why

On a Linux-based router, half the checklist isn't in the router's configuration at all. FRR's `vtysh` shell shows FRR's own settings. A review that reads only its `show running-config` would pass `r2` on SSH and SNMP without ever looking at them.

### How

**Predict.** `r2` was set up as quickly as `r1`. Which of the six items do you expect it to fail, and where would you look for each one?

Look at each daemon on its own terms, in `r2`'s terminal:

```bash on:r2
ps -o pid,args | grep -E "sshd|snmpd|zebra|syslogd|chronyd" | grep -v grep
sshd -T | grep -E "^(permitrootlogin|passwordauthentication|kbdinteractiveauthentication|banner)"
cat /etc/snmp/snmpd.conf
vtysh -c "show running-config"
```

| Command | What it shows |
|---|---|
| `ps -o pid,args` | every running process, with two columns: its process ID and its full command line. The `grep -E` keeps the five daemons this checklist cares about; `grep -v grep` drops the `grep` itself |
| `sshd -T` | the settings `sshd` really uses, after reading all its files, one lowercase keyword and value per line (sshd(8)). The `grep` keeps four of them |
| `cat /etc/snmp/snmpd.conf` | the SNMP agent's configuration file |
| `vtysh -c "show running-config"` | FRR's running configuration |

Measured before any change:

```text
   88 sshd: /usr/sbin/sshd [listener] 0 of 10-100 startups
   93 snmpd -Lf /var/log/snmpd.log -p /run/snmpd.pid
  138 /usr/lib/frr/zebra -d -F traditional -A 127.0.0.1 -s 90000000
permitrootlogin yes
passwordauthentication yes
kbdinteractiveauthentication yes
banner none
```

Read it in two halves.

**The processes.** Three of the five daemons run: `sshd` (the SSH server, listening for logins), `snmpd` (the SNMP agent, writing its own log to `/var/log/snmpd.log`) and `zebra` (FRR's core daemon). No `syslogd` and no `chronyd` ran, so nothing sends logs to `noc` and nothing keeps time.

**The SSH settings.**

| Line | Means | Item |
|---|---|---|
| `permitrootlogin yes` | root may log in over SSH | 1 fails |
| `passwordauthentication yes` | passwords are accepted | 1 fails |
| `kbdinteractiveauthentication yes` | keyboard-interactive login, another way to type a password, is on | 1 fails |
| `banner none` | no notice is shown before login | 2 fails |

`permitrootlogin yes` matters here, because the quick setup also let `noc`'s key into root's account: until you fix item 1, `ssh root@r2` from `noc` gives a root shell.

And `snmpd.conf` had `rocommunity public`: read-only access for anyone who sends the community `public`. Item 5 fails.

One thing is already right. FRR's daemons were started with `-A 127.0.0.1` (you can see it on the `zebra` line). That option sets the address of each daemon's own terminal port. With the loopback address, the ports are reachable only from inside `r2`, so SSH is the only remote way in. That is also why the login notice on `r2` belongs to `sshd`.

The pieces, each a Linux tool:

| Item | On `r2` |
|---|---|
| SSH | a drop-in in `/etc/ssh/sshd_config.d/` with `PermitRootLogin no`, `PasswordAuthentication no`, `KbdInteractiveAuthentication no` and `Banner /etc/issue.net`; then `kill -HUP` the listener |
| logging | FRR's `log syslog informational`, and BusyBox `syslogd -L -R 192.168.3.10` to keep a local copy and send everything to `noc` |
| time | `chronyd -x` with `server 192.168.3.10 iburst`. `-x` means chrony tracks `noc` without setting the clock: a container can't set the clock it shares with the VM that runs the lab (lesson `baseline-reading-what-a-container-cant-show`) |
| SNMP | `snmpd.conf` with `createUser mon SHA-256 mon-auth-pass AES mon-priv-pass` and `rouser mon priv`, and no community |
| spare port | `interface eth2` / `shutdown` in FRR |

A few of those need a word:

- A **drop-in** is a small extra file in `sshd_config.d/` that `sshd` reads along with its main file. Putting your settings there keeps them apart from the package's own file.
- `kill -HUP` sends the hang-up signal to the `sshd` listener, which makes it read its configuration again (sshd(8)).
- In `syslogd`, `-R 192.168.3.10` forwards every message to `noc`, and `-L` keeps a local copy as well.
- In `snmpd.conf`, `createUser` defines the SNMPv3 user and its two passwords. `rouser mon priv` gives that user read-only access, and only with privacy (encryption) on.

```show
title: "One checklist, two kinds of fix"
text: "Step through where each checklist item lives on r2: in FRR, or in a Linux daemon of its own."
simplifies: "Daemon restarts and the files' exact contents are left out; the drop-in's file name is shortened."
scene:
  type: tree
  from: "baseline-network-devices, FRR and Linux daemons on r2 (Task 3)"
  nodes:
    - {id: r2, label: "r2"}
    - {id: frr, parent: r2, label: "routing: FRR (vtysh)"}
    - {id: f_log, parent: frr, label: "log syslog informational"}
    - {id: f_eth2, parent: frr, label: "interface eth2: shutdown"}
    - {id: linux, parent: r2, label: "other services: Linux"}
    - {id: l_ssh, parent: linux, label: "SSH server: a drop-in"}
    - {id: l_syslog, parent: linux, label: "log forwarder: syslogd"}
    - {id: l_chrony, parent: linux, label: "clock: chronyd -x"}
    - {id: l_snmp, parent: linux, label: "SNMP agent: snmpd.conf"}
simulate:
  - caption: "FRR owns its interfaces and its own log messages: shutdown on eth2 (item 6), and log syslog so FRR's messages reach the system log (half of item 3)."
    mark: {f_eth2: {text: "item 6", tone: info}, f_log: {text: "item 3, FRR's part", tone: info}}
  - caption: "sshd takes items 1 and 2: PermitRootLogin, PasswordAuthentication and KbdInteractiveAuthentication no, and Banner /etc/issue.net. Then kill -HUP the listener."
    mark: {l_ssh: {text: "items 1, 2", tone: info}}
  - caption: "syslogd keeps a local copy (-L) and sends everything to noc (-R 192.168.3.10): the other half of item 3. FRR hands its messages to syslogd."
    mark: {l_syslog: {text: "item 3, to noc", tone: info}}
  - caption: "chronyd -x tracks noc without setting the clock a container shares with the VM (item 4). snmpd.conf gets the user mon, rouser mon priv and no community (item 5)."
    mark: {l_chrony: {text: "item 4", tone: info}, l_snmp: {text: "item 5", tone: info}}
  - caption: "Both kinds of fix land on the same router, and the same checks from noc test them. A review of vtysh alone would have seen only two of the seven settings."
    mark: {frr: {text: "2 settings", tone: muted}, linux: {text: "5 settings", tone: warn}}
```

**Task 3.** Bring `r2` up to the same checklist: SSH with keys only, no root login, the approved notice before login; logs to `noc`; time from `noc`; SNMPv3 with the `mon` user only; `eth2` down. Work in `r2`'s terminal.

### What happened

Measured on the lab after the fixes, one line from each of four checks:

```text
root@192.168.3.1: Permission denied (publickey).
^* 192.168.3.10                  8   6    17    25  +1946ns[+4393ns] +/- 7866ns
eth2@if122910    DOWN           aa:c1:ab:61:ed:0c <BROADCAST,MULTICAST>
04:28:56 from 192.168.3.1: <38>Dec 16 04:28:56 sshd[266]: Server listening on 0.0.0.0 port 22.
```

**Line 1, SSH (item 1).** This is a root login from `noc` that refuses to offer a key. The server's answer lists the login methods it still accepts, in brackets. Only `publickey` is left, so passwords are gone. This is the outside proof for passwords. It doesn't prove on its own that root is barred, because no key was offered. The quick setup also let `noc`'s key into root's account, so the proof for root is a login that does offer the key: it worked before the fix, and is refused now.

**Line 2, time (item 4).** `chronyc -n sources` lists the time sources `chronyd` knows. Read the line field by field (chronyc(1)):

| Field | Value | Means |
|---|---|---|
| mode | `^` | a server |
| state | `*` | the source `chronyd` follows |
| address | `192.168.3.10` | `noc` |
| stratum | `8` | `noc`'s distance from a reference clock, as `noc` reports it |
| poll | `6` | asks every 2⁶ = 64 seconds |
| reach | `17` | octal: the last four requests were all answered |
| last received | `25` | the last good answer was 25 seconds ago |
| last sample | `+1946ns[+4393ns] +/- 7866ns` | the offset from `noc`, adjusted then as measured, and its margin of error: a few millionths of a second |

**Line 3, the spare port (item 6).** `ip -br link` prints one line per interface: name, state, hardware address and flags. `eth2` is `DOWN`, and `UP` is missing from its flags, because FRR's `shutdown` set the link down. The `@if122910` after the name is the number of the interface at the other end of this container's virtual cable.

**Line 4, logging (item 3).** `noc` receives `r2`'s system log, starting with `sshd`'s own messages. `<38>` is 4 × 8 + 6: facility 4 (`auth`, security messages) and severity 6 (informational). The time comes twice: when `noc` received the line, and when `r2` wrote it.

And for item 5: `snmpget -v2c -c public` to `192.168.3.1` now times out, while SNMPv3 returns `STRING: r2`.

```quiz
question: "vtysh's show running-config on r2 looks clean. Why isn't that enough for the review?"
choices:
  - text: "SSH, SNMP, syslog and NTP on r2 are Linux daemons with their own files, which FRR's configuration doesn't show"
    correct: true
    why: "On a Linux-based router, the management plane is mostly the operating system's."
  - text: "show running-config hides passwords"
    why: "It may, but the gap here is whole services that FRR doesn't manage."
  - text: "FRR's configuration is only read at boot"
    why: "show running-config shows the live configuration; the problem is what it covers."
```

## Part 4 — The checklist as a script

### Why

A checklist run by hand on two routers takes a morning. On two hundred, it never gets done. A script that runs each check from `noc` and prints PASS or FAIL is the network team's version of the server scan. It repeats exactly, it can be compared run to run, and its output is the evidence.

### How

Write one line per item and router. A small function keeps it readable:

```bash
r() { if eval "$2" >/dev/null 2>&1; then echo "PASS $1"; else echo "FAIL $1"; fi; }
r "r2 6 spare port off" 'ssh r2 "ip -br link show eth2" | grep -q DOWN'
```

Read it in two lines.

- **Line 1 defines a function `r`** with two arguments. `$1` is the label to print. `$2` is the check, a shell command in quotes. `eval` runs that command, and `>/dev/null 2>&1` hides its output. If the command succeeds (exit code 0), `r` prints `PASS` and the label; otherwise `FAIL` and the label.
- **Line 2 uses it.** The label is `r2 6 spare port off`: router, item number, item. The check logs in to `r2`, prints `eth2`'s one-line state, and `grep -q DOWN` succeeds only if the word `DOWN` is there.

Every other check follows the same shape. Pick the outside test from your checklist (an SSH login, an SNMP request, a line in `noc`'s log) and wrap it in `r`.

```show
title: "A script as the evidence"
text: "Step through one run of check-devices.sh on noc after Tasks 2 and 3."
simplifies: "Two routers; the same loop works for a list of devices from an inventory."
scene: {type: terminal, host: "root@noc: ~", prompt: "#", from: "baseline-network-devices, check-devices.sh on noc after Tasks 2 and 3"}
simulate:
  - caption: "Each check asks from outside: an SSH login, an SNMP request, a line in noc's log. r1 gets one check per item."
    run:
      cmd: bash /root/check-devices.sh
      out: |
        PASS r1 1 ssh with a key
        PASS r1 2 banner
        PASS r1 3 remote logging
        PASS r1 4 ntp
        PASS r1 5 snmpv3 only
        PASS r1 6 spare port off
      hl: {PASS r1 5 snmpv3 only: ok}
  - caption: "r2 gets seven, because item 1 is checked twice there: keys only, and no root login."
    run:
      out: |
        PASS r2 1 ssh keys only
        PASS r2 1 no root login
        PASS r2 2 banner
        PASS r2 3 remote logging
        PASS r2 4 ntp
        PASS r2 5 snmpv3 only
        PASS r2 6 spare port off
      hl: {PASS r2 1 ssh keys only: ok, PASS r2 1 no root login: ok}
  - caption: "13 lines, all PASS: that printout is the evidence for the auditor, each line matching a line of checklist.txt. Run before the fixes, the same script prints a FAIL for every finding."
```

**Task 4.** Write `/root/check-devices.sh` on `noc`: it checks every item of your checklist on both routers and prints one `PASS` or `FAIL` line per check, at least eight in all. Run it and make every line `PASS`.

### What happened

Measured on the lab, after Tasks 2 and 3:

```text
PASS r1 1 ssh with a key
PASS r1 2 banner
PASS r1 3 remote logging
PASS r1 4 ntp
PASS r1 5 snmpv3 only
PASS r1 6 spare port off
PASS r2 1 ssh keys only
PASS r2 1 no root login
PASS r2 2 banner
PASS r2 3 remote logging
PASS r2 4 ntp
PASS r2 5 snmpv3 only
PASS r2 6 spare port off
```

That is 13 lines: six for `r1` and seven for `r2`. Each says the router, the checklist item and what was tested, so anyone reading it can match it to a line of `/root/checklist.txt`.

Run it before the fixes and the same script lists every finding. The no-root-login line works because root on `r2` trusts `noc`'s key: a login that fails for lack of any key would pass this test whether or not `r2` allows root. Run it every night with a timer, like the server scan in lab `baseline-scan-drift`, and it becomes drift detection for the network: a FAIL the morning after someone's "quick change".

```quiz
question: "The script uses snmpget -v2c -c public and expects no answer. Why check it that way, rather than reading the SNMP configuration?"
choices:
  - text: "It tests what an attacker would try, so it also catches defaults and settings you didn't know about"
    correct: true
    why: "That is how r1's factory community was found."
  - text: "Reading configuration needs a password"
    why: "The script already logs in over SSH; the reason is what the test proves."
  - text: "snmpget is faster"
    why: "Speed isn't the point; an outside test doesn't depend on knowing where a setting lives."
```

## Summary

- You wrote a six-item baseline for routers that no scanner covers, held two routers to it, and turned it into a script whose output is the evidence.
- The management plane is how people and tools reach a router. A stolen password there becomes control of the network, so that is what the checklist covers.
- Each checklist line says what must be true, which control asks for it, and how to check it from outside.
- An outside check also finds settings nobody typed. The first router answered a factory community string that you never configured.
- SR Linux keeps every management service in one configuration tree. On a Linux-based router most of them are separate daemons with their own files, which the routing suite's configuration doesn't show.
- SNMPv3 replaces the shared, clear-text community string with named users, authentication and encryption.
- A script that prints PASS or FAIL for each item can be repeated and compared, so run on a schedule it finds drift.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Management plane | How people and tools reach the device, what is logged, and what time it says | Introduction |
| Data plane | The traffic the router forwards for everyone else | Introduction |
| NDM SRG | DISA's management requirements for any network device | Concepts for this lab |
| NDM STIG | A vendor's version of those requirements, as rules for one product | Concepts for this lab |
| Community string | A shared word, sent in clear text, that older SNMP accepts instead of a login | Concepts for this lab |
| SNMPv3 | The SNMP version with named users, authentication and privacy | Concepts for this lab |
| Least functionality | NIST control CM-7: unused interfaces and services are off | Concepts for this lab |
| Running configuration | The configuration that has been committed | Part 2 — Hold r1 to it |
| Drop-in | A small extra file the SSH server reads along with its main file | Part 3 — Hold r2 to it |
| Priority value | The number that starts a syslog message and packs its facility and severity | Part 2 — Hold r1 to it |

## Verify

```console
labctl check baseline-network-devices
```

The **Checks** panel runs the same checks.

## Security lens

- The management plane is the target. A router that forwards perfectly but lets anyone log in or read SNMP is a hardened router for the attacker.
- The lab's SNMPv3 and test passwords are in this workbook. On a real network they come from a secrets store, and the script reads them from there, not from its own text.
- Notice it: SNMP requests with a wrong community or user show up in the agent's counters and logs. Sent to `noc`, they are an early sign of someone mapping the network.
- Central logs only help if the time is right, and they are evidence only if they are kept and protected: module 39-cyber-logging. Item 4 is what makes `r1`'s and `r2`'s lines line up with each other in `remote.log`.

## Further consideration

1. Your checklist has six items. Which item would you add first for a router that sits on the internet edge, and which control would it name?
2. `r1` has platform accounts you didn't create. How would you decide which accounts a device may have, and how would your script check that?
3. Your script checks the routers when it runs. What would it miss about a change someone makes by hand between two runs, and how would you close that gap?

## Reference

- [NIST SP 800-53 Rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final): AC-8, AC-17(2), AU-4(1), AU-8, AU-9(2), CM-7, IA-2, IA-3, SC-8, SC-45(1) (Concepts, Part 1); the guidance of AU-4(1) on AU-9(2)'s purpose, of CM-7 on default services and unused ports, and of SC-45(1) on uniform time stamps (Concepts).
- [stigviewer.com, Cisco IOS XR Router NDM STIG](https://stigviewer.com/stigs/cisco_ios_xr_router_ndm): the release of 26 February 2026, 27 rules (What's real here).
- [stigviewer.com, Cisco IOS XR Router NDM STIG, V-216547](https://stigviewer.com/stigs/cisco_ios_xr_router_ndm/2026-02-26/finding/V-216547) and [V-216535](https://stigviewer.com/stigs/cisco_ios_xr_router_ndm/2026-02-26/finding/V-216535): two syslog servers, and redundant time sources (Part 1, Going deeper).
- [RFC 3410, Introduction to SNMPv3](https://www.rfc-editor.org/rfc/rfc3410.html) (December 2002), §3.4 and §5: the community-string scheme as a known weakness, security deferred to "later", SNMPv2c without security and with community strings (Concepts, Parts 2 and 3).
- [RFC 3414, the User-based Security Model](https://www.rfc-editor.org/rfc/rfc3414.html): authentication and privacy in SNMPv3 (Concepts, Parts 2 and 3).
- [snmpcmd(1)](https://www.net-snmp.org/docs/man/snmpcmd.html): the options `snmpget` shares, `-v`, `-c`, `-t`, `-r`, `-l`, `-u`, `-a`, `-A`, `-x`, `-X` (Part 2).
- [RFC 5424, The Syslog Protocol](https://www.rfc-editor.org/rfc/rfc5424.html) §6.2.1: the priority value, facilities and severities (Parts 2 and 3).
- [RFC 5424, The Syslog Protocol](https://www.rfc-editor.org/rfc/rfc5424.html#section-8.5), §8.5, §8.7 and §8.8: lost, discarded, modified and readable messages (Concepts).
- [Wikipedia, SSH](https://en.wikipedia.org/wiki/SSH), "Historical development": Tatu Ylönen, Helsinki University of Technology, 1995, the password-sniffing attack and the protocols SSH was meant to replace, citing Ylönen (Concepts).
- [T. Ylönen, The new skeleton key: changing the locks in your network environment, SC Magazine UK (2 April 2013)](https://web.archive.org/web/20170820162632/https://www.scmagazineuk.com/the-new-skeleton-key-changing-the-locks-in-your-network-environment/article/545848/): Ylönen's own account of finding a password sniffer attack in his university network in Helsinki and writing SSH to protect data in transit; his [SSH Port](https://www.ssh.com/academy/ssh/port) story gives 1995 and the aim of replacing telnet and ftp (Concepts).
- [SR Linux documentation](https://documentation.nokia.com/srlinux/): `info from running` and `from state`, banners, logging, NTP and SNMP configuration (Part 2).
- [FRR documentation, basic commands](https://docs.frrouting.org/en/latest/basic.html): `log syslog`, and the `-A` option that sets the daemons' terminal address (Part 3).
- [FRR documentation, zebra](https://docs.frrouting.org/en/latest/zebra.html): `shutdown` on an interface (Part 3).
- [sshd(8)](https://man.openbsd.org/sshd): `-T`, extended test mode; `SIGHUP` to reread the configuration (Part 3).
- [sshd_config(5)](https://man.openbsd.org/sshd_config): `PermitRootLogin`, `PasswordAuthentication`, `KbdInteractiveAuthentication`, `Banner` (Part 3).
- [snmpd.conf(5)](https://www.net-snmp.org/docs/man/snmpd.conf.html): `createUser`, `rouser`, `rocommunity` (Part 3).
- [chrony documentation](https://chrony-project.org/documentation.html): chronyd(8) `-x`, don't control the system clock; chronyc(1) `sources` and its columns (Part 3).
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): `ip -br link` and its columns (Part 3).
- [BusyBox command help](https://busybox.net/downloads/BusyBox.html): `syslogd -R` and `-L` (Part 3).
- Every output above measured on the lab (Parts 2 to 4).
